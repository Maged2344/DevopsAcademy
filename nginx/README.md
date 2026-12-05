# Nginx — DevOps Academy

The reverse proxy + static file server for the site. This folder contains **one file**: `nginx.conf` — the complete server configuration baked into the `web` Docker image.

---

## How this file reaches the server

```
nginx/nginx.conf
     │
     │  COPY (frontend/Dockerfile)
     ▼
web image: magedmohamed/devopsacademy-web  (/etc/nginx/conf.d/default.conf)
     │
     │  docker run (docker-compose.yml)
     ▼
devopsacademy-web container — ports 80 + 443 published
```

> ⚠️ **The config is BAKED INTO the image, not mounted.** Editing `nginx.conf` does nothing until the image is rebuilt:
> ```bash
> docker compose up -d --build web
> ```
> (Unlike the monitoring configs, which are mounted read-only and only need a restart.)

---

## Traffic flow

```
Internet → Cloudflare (proxied, Full strict) → AWS EC2 :443 → nginx container
   │
   ├─ /                    → static site files (frontend/, baked into the image)
   ├─ /api/chatbot         → backend:3000  (long timeouts — LLM responses)
   ├─ /api/*               → backend:3000  (no-cache, always fresh data)
   ├─ /grafana/            → grafana:3000  (WebSocket-enabled sub-path proxy)
   ├─ /jenkins/            → HOST :8080 via host.docker.internal (native Jenkins)
   └─ /nginx_status        → stub_status (scraped by nginx-exporter → Prometheus)
```

- **HTTP :80** exists only to `301`-redirect everything to HTTPS
- **HTTPS :443** terminates TLS with the Let's Encrypt certs and serves HTTP/2
- Cloudflare → origin is Full (strict): Cloudflare verifies the origin's real certificate

---

## Configuration map (`nginx/nginx.conf`)

| Block | What it does |
|-------|--------------|
| `server :80` | 301-redirects all HTTP → HTTPS |
| `server :443 ssl` | The real site — TLS 1.2/1.3, HTTP/2, session reuse |
| `location /nginx_status` | `stub_status` counters for the nginx-exporter (private-ACL) |
| security headers | `X-Frame-Options`, `X-Content-Type-Options`, `X-XSS-Protection`, HSTS (1 year) |
| `location /api/chatbot` | Proxy to backend with **120s read timeout** (LLM calls are slow) + no-cache |
| `location /api/` | Proxy to backend — headers forwarded (`X-Real-IP`, `X-Forwarded-*`), no-cache |
| `location ^~ /grafana/` | Proxy to Grafana with **WebSocket upgrade** headers (live panels) |
| `location /jenkins/` | Proxy to the **native Jenkins on the host** (`host.docker.internal:8080`, set via compose `extra_hosts`) with WebSocket + 100MB upload limit |
| `location /` | `try_files $uri $uri/ /index.html` — SPA fallback, no raw 404s |
| images regex | 1-day browser cache |
| css/js regex | **no-cache** — visitors always get the latest code after a deploy |

---

## Certificates — how the paths line up

```
Host (EC2)                        web container
/etc/letsencrypt/  ──── :ro ────►  /etc/nginx/ssl/
  live/devopsacademy.cloud-stacks.com/
    fullchain.pem                    → ssl_certificate
    privkey.pem                      → ssl_certificate_key
```

The host's `/etc/letsencrypt` is mounted **read-only** at `/etc/nginx/ssl`, so nginx.conf's paths (`/etc/nginx/ssl/live/…`) resolve to certbot's live certs.

**Renewal integration:** certbot's renewal hooks on the host stop/start the `devopsacademy-web` container, so after each renewal nginx picks up the fresh certs. Verify with `certbot renew --dry-run`.

---

## Testing & applying changes

```bash
# 1. Edit nginx/nginx.conf, then rebuild + restart the web container
docker compose up -d --build web

# 2. Validate config (inside the running container)
docker compose exec web nginx -t

# 3. Check live headers / redirect behavior
curl -I https://devopsacademy.cloud-stacks.com          # expect 200/301 behaviors
curl -s -o /dev/null -w "%{http_code}\n" https://devopsacademy.cloud-stacks.com   # 200
```

---

## ⚠️ Hardening notes

1. **`/nginx_status` ACL is broader than intended** — `allow 172.0.0.0/8` includes Docker's bridge networks (172.16–31.x.x, where `nginx-exporter` lives) but also ~16M *public* IPs (172.0–15.x.x, 172.32+). Loopback (127.0.0.1) is **not** allowed, so a `curl localhost:8080/nginx_status` from inside the container gets 403. Tighter version:
   ```nginx
   allow 172.16.0.0/12;   # Docker networks only
   allow 10.0.0.0/8;      # private ranges
   allow 192.168.0.0/16;
   deny all;
   ```
   (The exporter works fine as-is — `nginx` scrape target is UP — this is defense-in-depth, not a breakage.)
2. **Single `nginx.conf`, no `http` context** — this file is a `conf.d/default.conf` include; global tuning (worker count, gzip, log formats) comes from the stock `nginx:alpine` image defaults.
3. **`X-XSS-Protection` is legacy** — modern browsers ignore it; the content-security path to hardening next would be a `Content-Security-Policy` header.
