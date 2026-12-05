# 💻 Local Deployment — every command to run the stack on your PC

Run the **full `docker-compose.yml` stack** (10 containers: web, backend,
mongo + 7 monitoring containers) on your laptop — no Ansible, no server.
This is the lab/development environment.

The stack publishes its ports locally, so everything is reachable from the
browser on this machine:

| Service | URL |
|---|---|
| Site (web) | `https://localhost` (port 80 301-redirects to 443) |
| Prometheus | `http://localhost:9090` (loopback-bound) |
| Grafana | `http://localhost:3001` (loopback-bound; set `GRAFANA_ROOT_URL` in `.env` — step 1b — so login redirects stay on localhost) |
| cAdvisor | `http://localhost:8081` (loopback-bound) |
| Alertmanager | `http://localhost:9093` (loopback-bound) |

The browser warns about the self-signed certificate — expected locally.

---

## 0. Prerequisites

```bash
docker --version                      # any recent Docker Engine
docker compose version                # v2+ (the compose plugin)
```

> The old `docker-compose` (v1.29.2, pip-installed) can't parse modern compose
> files. On this PC an alias in `~/.bashrc` routes it to the v2 plugin:
> `alias docker-compose='docker compose'` — activate with `source ~/.bashrc`
> (or just use `docker compose` with a space). Verify:
>
> ```bash
> docker-compose version               # should print v5.x (plugin), NOT 1.29.2
> ```

---

## 1. One-time setup (2 steps)

### 1a. Self-signed TLS certificate (needs sudo, run ONCE)

The `web` container mounts `/etc/letsencrypt` read-only and nginx refuses to
start without a cert. Create a self-signed bootstrap (same trick the Ansible
app role uses on a fresh server):

```bash
sudo mkdir -p /etc/letsencrypt/live/devopsacademy.cloud-stacks.com
sudo openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout /etc/letsencrypt/live/devopsacademy.cloud-stacks.com/privkey.pem \
  -out /etc/letsencrypt/live/devopsacademy.cloud-stacks.com/fullchain.pem \
  -subj "/CN=devopsacademy.cloud-stacks.com"
```

> The cert's **folder name** must stay `devopsacademy.cloud-stacks.com`
> (nginx.conf references that exact path) — but you browse via
> `https://localhost`; the CN mismatch is harmless because the cert is
> self-signed either way.

### 1b. Optional — local secrets via `.env` (gitignored)

Every env var has a fallback, so this is optional. To override locally
(different JWT secret, SMTP emails, Grafana login), create `.env`:

```bash
cat > .env <<'EOF'
# Optional local overrides (gitignored). Compose reads this automatically.
JWT_SECRET=local-dev-secret-change-me
SMTP_USER=             # empty = enrollment emails disabled
SMTP_PASS=
NOTIFY_EMAIL=
GRAFANA_USER=admin
GRAFANA_PASS=devops2026
GRAFANA_ROOT_URL=http://localhost:3001/   # keep Grafana on localhost (otherwise its
                                          # redirects go to the server's domain)
EOF
```

---

## 2. Start the stack

```bash
cd ~/CloudStacks/DevopsAcademy
docker compose up -d --build          # build images + start all 10 containers
```

First build takes a few minutes (npm install for the backend, nginx image
build). Subsequent starts reuse the cache.

---

## 3. Verify

### From the browser (ports are published locally)

```bash
# Site:  https://localhost          (self-signed warning → click through)
# Prometheus:  http://localhost:9090
# Grafana:     http://localhost:3001   (login admin / devops2026)
# cAdvisor:    http://localhost:8081
# Alertmanager: http://localhost:9093
```

### From the terminal

```bash
# All 10 containers up?
docker compose ps

# Site answers (HTTP → 301 → HTTPS):
curl -sI http://localhost | head -1                              # HTTP/1.1 301
curl -sk https://localhost | head -3                             # homepage HTML

# Backend API:
curl -s http://localhost:80/api/courses | head -c 200

# Prometheus healthy + scraping:
curl -s http://localhost:9090/-/healthy
curl -s 'http://localhost:9090/api/v1/targets' | grep -o '"health":"[a-z]*"' | sort | uniq -c
```

Grafana login: `admin` / `devops2026` (or your `.env` values).

---

## 4. Everyday commands

```bash
# Code changed → rebuild + restart just the app containers:
docker compose up -d --build web backend

# Follow logs:
docker compose logs -f                 # everything
docker compose logs -f backend web     # just the app
docker compose logs --tail 50 backend

# Restart one service:
docker compose restart prometheus      # picks up monitoring/ config changes

# Reload monitoring config after editing monitoring/:
docker compose restart prometheus alertmanager

# Stop everything (keeps containers + data):
docker compose stop

# Start again:
docker compose start

# Tear down (removes containers + networks, KEEPS volumes/data):
docker compose down

# Nuclear — wipe data volumes too (mongo users, grafana dashboards):
docker compose down -v

# Clean dangling images after rebuilds:
docker image prune -f
```

---

## 5. Restore the Mongo backup locally (optional)

```bash
gunzip -c ~/CloudStacks/devopsacademy-mongo-backup-*.tar.gz | \
  docker compose exec -T mongo mongorestore --archive --drop
```

---

## 6. Troubleshooting

| Symptom | Cause + fix |
|---|---|
| `port is already allocated` on 80/443/9090 | Something else holds the port — check `sudo ss -ltnp \| grep :80` (or the stray-containers row above), stop it, re-run `docker compose up -d` |
| web container restarts / nginx: `no "ssl_certificate" is defined` | The cert from step 1a is missing. Run the openssl block once. |
| `port is already allocated` on 9090/9093 | Stray containers from earlier experiments (no `devopsacademy-` prefix, so `compose down` won't touch them): `docker ps --format '{{.Names}}'` → `docker rm -f <name>` |
| `mongo` auth errors after restore | Volume has old data — `docker compose down -v && docker compose up -d`, then restore again |

---

## 7. Local vs the Ansible-deployed server

| | PC (this runbook) | Server (ansible/) |
|---|---|---|
| Ports | 80/443 published + loopback monitoring (9090/3001/8081/9093) | 80/443 published, UFW-gated |
| TLS | self-signed bootstrap — browser warning expected, click through | real Let's Encrypt + renewal cron |
| Jenkins | not installed (native, server-only) | installed by the jenkins role |
| Secrets | optional `.env` (fallbacks apply) | `.env` rendered by the app role |
| Monitoring | same containers/configs from `monitoring/` | same |
| Data | local volumes (`docker compose down -v` wipes) | server volumes + backup cron |
