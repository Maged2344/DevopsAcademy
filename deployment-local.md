# 💻 Local Deployment — every command to run the stack on your PC

Run the **full `docker-compose.yml` stack** (10 containers: web, backend,
mongo + 7 monitoring containers) on your laptop — no Ansible, no server.
This is the lab/development environment.

**One rule on this PC:** nothing is published to host ports. The PC-only
override file (step 3) strips every port binding, so all access goes through
the compose network via `docker compose exec` — no conflicts with anything
else running on the machine.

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

## 1. One-time setup (3 steps)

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

### 1b. The PC-only override file (zero host ports)

`docker-compose.override.yml` is **gitignored** (PC-only). It strips every
published port so nothing binds 80/443/9090/3001/8081/9093 on your machine.
Create it in the repo root if it doesn't exist:

```bash
cat > docker-compose.override.yml <<'EOF'
# PC-only override (gitignored) — strip ALL published host ports.
# !override replaces (not merges) the ports list from docker-compose.yml.
# Access everything via `docker compose exec` on the compose network.
services:
  web:
    ports: !override []
  prometheus:
    ports: !override []
  grafana:
    ports: !override []
  cadvisor:
    ports: !override []
  alertmanager:
    ports: !override []
EOF
```

Verify it parses and nothing is published:

```bash
docker compose config | grep -A2 "ports:" | head   # should show NO mappings
```

### 1c. Optional — local secrets via `.env` (gitignored)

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

```bash
# All 10 containers up?
docker compose ps

# Site answers through the compose network (HTTP → 301 → HTTPS):
docker compose exec web curl -sI http://localhost | head -1      # HTTP/1.1 301
docker compose exec web curl -sk https://localhost | head -3     # homepage HTML

# Backend API:
docker compose exec web curl -s http://backend:5000/api/courses | head -c 200

# Prometheus healthy + scraping:
docker compose exec web curl -s http://prometheus:9090/-/healthy
docker compose exec prometheus wget -qO- \
  'localhost:9090/api/v1/targets' 2>/dev/null | grep -o '"health":"[a-z]*"' | sort | uniq -c

# Grafana login page (through nginx, sub-path):
docker compose exec web curl -sk -o /dev/null -w "%{http_code}\n" https://localhost/grafana/login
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
| `services.web.ports: [] is invalid` or unknown tag `!override` | You're on compose **v1** (`docker-compose` 1.29.2). Use `docker compose` (space) or the `~/.bashrc` alias — the v2 plugin parses `!override`. |
| web container restarts / nginx: `no "ssl_certificate" is defined` | The cert from step 1a is missing. Run the openssl block once. |
| `port is already allocated` on 9090/9093 | Stray containers from earlier experiments (no `devopsacademy-` prefix, so `compose down` won't touch them): `docker ps --format '{{.Names}}'` → `docker rm -f <name>` |
| `mongo` auth errors after restore | Volume has old data — `docker compose down -v && docker compose up -d`, then restore again |
| Override not applied | It must sit **next to** `docker-compose.yml` (repo root) and be named exactly `docker-compose.override.yml`. Check with `docker compose config` |

---

## 7. Local vs the Ansible-deployed server

| | PC (this runbook) | Server (ansible/) |
|---|---|---|
| Ports | **none published** — access via `docker compose exec` | 80/443 published, UFW-gated |
| TLS | self-signed bootstrap (browser warning irrelevant — nothing published) | real Let's Encrypt + renewal cron |
| Jenkins | not installed (native, server-only) | installed by the jenkins role |
| Secrets | optional `.env` (fallbacks apply) | `.env` rendered by the app role |
| Monitoring | same containers/configs from `monitoring/` | same |
| Data | local volumes (`docker compose down -v` wipes) | server volumes + backup cron |
