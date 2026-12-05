# DevOps Walkthrough — From "Frontend + Backend" to Production

The developer hands you two folders: `frontend/` (static HTML/CSS/JS) and
`backend/` (Node.js/Express API). Here is every step to turn that into a
deployed, monitored, CI/CD-driven production platform — the exact path this
repo followed.

```
 Developer gives you          DevOps delivers
 ─────────────────────        ────────────────────────────────────────────
 frontend/  +  backend/   ──►  Dockerfile(s) → docker-compose → nginx
                               → monitoring → Terraform (AWS)
                               → Ansible (server config) → TLS
                               → Jenkins + GitHub Actions → DNS
                               → live, monitored, auto-deploying site
```

Each step below references the real file that implements it in this repo.

---

## Step 0 — Understand What You Were Given

Before containerizing anything:

1. **Run it locally from the source** to learn its shape:
   - Backend: `cd backend && npm install && node server.js` → note the port (`3000`), env vars it reads (`MONGO_URI`, `JWT_SECRET`, `SMTP_*`)
   - Frontend: static files — no build step, just needs an HTTP server
2. **Inventory the external dependencies**: MongoDB (which port? `27017`), email (SMTP), the API path prefix (`/api/*`)
3. **Decide the target shape** (this project): one VM, Docker Compose stack, nginx as entry point, Prometheus/Grafana for monitoring, Jenkins for CI/CD, AWS for hosting.

> Rule of thumb: containerize, don't refactor. The DevOps job is to ship the
> developer's code unchanged — config and infrastructure are your layer.

---

## Step 1 — Dockerfile for the Backend

**File: `backend/Dockerfile`**

```dockerfile
FROM node:20-alpine

WORKDIR /app

# Copy ONLY package.json first → npm layer is cached; it re-runs only
# when dependencies change, not on every code edit.
COPY package.json ./
RUN npm install --production

# Then the code (changes often → last)
COPY server.js ./

EXPOSE 3000

CMD ["node", "server.js"]
```

Key decisions:
- **Alpine base** → small image, fast pulls
- **Layer order = cache strategy**: dependencies before code
- **No secrets in the image** — env vars are injected at runtime by Compose
- Pin the runtime (`node:20-alpine`), never `node:latest`

Test it:
```bash
docker build -t devopsacademy-backend ./backend
docker run --rm -p 3000:3000 devopsacademy-backend   # needs MONGO_URI + JWT_SECRET
```

---

## Step 2 — Dockerfile for the Frontend

The frontend is static files → they get **baked into an nginx image**.

**File: `frontend/Dockerfile`**

```dockerfile
FROM nginx:alpine

# Remove nginx's default welcome page
RUN rm -rf /usr/share/nginx/html/*

# Copy the site files
COPY frontend/index.html /usr/share/nginx/html/
COPY frontend/styles.css /usr/share/nginx/html/
COPY frontend/script.js  /usr/share/nginx/html/
# ... (rest of the pages/assets — see frontend/Dockerfile)

# Bake the reverse-proxy config INTO the image
COPY nginx/nginx.conf /etc/nginx/conf.d/default.conf

EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]
```

Key decisions:
- The nginx config is **baked in**, so proxy changes require a rebuild
  (`docker compose up -d --build web`) — a deliberate trade-off: the image is
  self-contained and reproducible
- **Build context matters**: the Dockerfile copies from `frontend/` AND
  `nginx/`, so the build context must be the **repo root**:
  ```bash
  docker build -f frontend/Dockerfile -t devopsacademy-web .
  ```
  (This bit us more than once — see the CI/CD step.)

---

## Step 3 — Nginx Reverse Proxy (the Traffic Entry Point)

**File: `nginx/nginx.conf`**

One container owns all inbound traffic. It does four jobs:

```nginx
# 1. HTTP → HTTPS redirect (also serves ACME challenges during renewals)
server {
    listen 80;
    return 301 https://$host$request_uri;
}

# 2. TLS termination (Let's Encrypt certs, TLSv1.2/1.3, HTTP/2)
server {
    listen 443 ssl;
    http2 on;
    ssl_certificate     /etc/nginx/ssl/live/<domain>/fullchain.pem;
    ssl_certificate_key /etc/nginx/ssl/live/<domain>/privkey.pem;

    # 3. Security headers on every response
    add_header X-Frame-Options        "SAMEORIGIN" always;
    add_header X-Content-Type-Options "nosniff"     always;
    add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;

    # 4. Routing
    root  /usr/share/nginx/html;              # static site (baked in)
    location /api/     { proxy_pass http://backend:3000/api/; }  # Node API
    location /grafana/ { proxy_pass http://grafana:3000/;   }  # dashboards
    location /nginx_status { stub_status; allow 172.0.0.0/8; deny all; }  # metrics
}
```

Why a proxy layer at all: one public port pair (80/443), TLS in one place,
internal services never exposed, routing by path.

---

## Step 4 — Docker Compose: the Application Stack

**File: `docker-compose.yml`**

Start with the three app services:

```yaml
services:
  web:                        # nginx — entry point
    build: { context: ., dockerfile: frontend/Dockerfile }
    image: <dockerhub-user>/devopsacademy-web:latest
    ports: ["80:80", "443:443"]
    volumes:
      - ${TLS_CERT_DIR:-/etc/letsencrypt}:/etc/nginx/ssl:ro   # host certs
    depends_on: [backend]

  backend:                    # Node.js API
    build: ./backend
    image: <dockerhub-user>/devopsacademy-backend:latest
    environment:
      - MONGO_URI=mongodb://mongo:27017/devopsacademy   # compose DNS name
      - JWT_SECRET=${JWT_SECRET:?JWT_SECRET missing}    # fail-fast guard

  mongo:                      # database
    image: mongo:7
    volumes:
      - mongo_data:/data/db        # named volume → survives recreation

volumes:
  mongo_data:
```

Practices that pay off later:
- **Service names are DNS names** inside the compose network (`backend`,
  `mongo` — no IPs, no host ports between containers)
- **Fail-fast env vars** (`${JWT_SECRET:?...}`): compose refuses to start
  without required secrets — mistakes surface at deploy time, not 3am
- **Named volumes** for anything that must survive container recreation
- **Only web publishes ports**; everything else is internal

Test locally:
```bash
cp .env.example .env      # fill in JWT_SECRET, GRAFANA_PASS
docker compose up -d
curl -I http://localhost  # expect 301 → https
```

---

## Step 5 — Secrets & Environment

**Files: `.env.example` (committed) + `.env` (gitignored)**

1. Commit a **template** with every variable and empty/default values
2. `.env` is gitignored — real values only ever live on the server
3. Ansible renders the server's `.env` from a template (Step 8); Compose
   fails fast without the required ones (Step 4)
4. Jenkins/GitHub Actions secrets hold the **registry + server** credentials
   (Step 10) — never the app runtime secrets

---

## Step 6 — Monitoring Stack (build it with the app, not after)

**Files: `monitoring/prometheus/prometheus.yml`, `monitoring/prometheus/alerts.yml`,
`monitoring/grafana/provisioning/`, `monitoring/alertmanager/`**

Add to the same compose file — 6 more services:

| Service | Role |
|---------|------|
| `prometheus` | Scrapes every target every 15s, stores 30d, evaluates alerts |
| `node-exporter` | Host metrics (mounts host `/proc`, `/sys`, `/` **read-only**) |
| `nginx-exporter` | Web metrics via nginx `stub_status` |
| `mongodb-exporter` | DB stats (`--collect-all`) |
| `cadvisor` | Per-container CPU/memory/restarts (**privileged**) |
| `grafana` | Dashboards, auto-provisioned from `provisioning/` |
| `alertmanager` | Alert routing/grouping |

Non-negotiables:
- **Loopback-only bindings** for admin UIs — `127.0.0.1:9090:9090` etc. Access
  via SSH tunnel, never the internet
- **Configs mounted read-only**, not baked → a restart applies changes, no rebuild
- **Alert rules as code** (`alerts.yml`): 4 groups — vm (CPU/mem/disk +
  *predictive disk-full*), app (`up` checks, p95 latency, error rates),
  containers (crash loops), mongodb
- **Dashboards as code**: provisioning dir auto-loads datasource + dashboards

---

## Step 7 — Provision the Cloud with Terraform

**Files: `terraform/`** — root module + 4 modules, AWS provider v5

```
terraform/
├── main.tf                 # wires the 4 modules
├── modules/networking/     # VPC 10.0.0.0/16, subnet, IGW, security group (22/80/443)
├── modules/compute/        # EC2 t3.large, Ubuntu 24.04, Elastic IP, key pair
│   └── scripts/user_data.sh    # cloud-init: installs Docker + Compose on first boot
├── modules/storage/        # encrypted EBS 100GB gp3 + DLM daily snapshots (30d)
└── modules/dns/            # Route53 (inactive here — zone lives on Cloudflare)
```

Sequence:
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # region, instance type, SSH key, tags
terraform init
terraform plan      # read the plan. every time.
terraform apply
terraform output ssh_connection_command
```

Why IaC and not console-clicking: the whole server is reproducible in minutes,
reviewable in git, tagged (`project`, `environment`, `managed_by=terraform`),
and backed up by policy (DLM), not memory.

> The `user_data` script is the bridge between Terraform and Ansible: cloud-init
> installs Docker on first boot; Ansible (next step) configures everything else.

---

## Step 8 — Configure the Server with Ansible

**Files: `ansible/`** — 5 idempotent roles, 5 playbooks

| Role | Configures |
|------|-----------|
| `common` | Packages, swap, **UFW**, **fail2ban**, sysctl, app user |
| `docker` | Docker Engine + Compose, daemon config, prune cron |
| `app` | Clone repo, **render `.env`** from template, compose up, health check, backups |
| `ssl` | certbot + Let's Encrypt issuance + renewal cron |
| `jenkins` | Native Jenkins LTS + full auto-config (Groovy init: admin, credentials, pipeline job) |

Run order on a fresh server:

```bash
cd ansible
SERVER_IP=<instance-ip> ansible-playbook playbooks/setup.yml    # 1. OS + Docker
SERVER_IP=<instance-ip> ansible-playbook playbooks/deploy.yml   # 2. app: clone → .env → compose up
SERVER_IP=<instance-ip> ansible-playbook playbooks/ssl.yml      # 3. real TLS cert
SERVER_IP=<instance-ip> ansible-playbook playbooks/jenkins.yml  # 4. CI/CD server
```

(or all-in-one: `playbooks/site.yml`)

Hard-won lessons baked into these playbooks:
- **The app-only deploy must render `.env` itself** — assuming "someone ran the
  app role before" breaks on every fresh server
- **Idempotency**: safe to re-run any playbook at any time
- **Secrets from group_vars**, files `0600`, owned by the app user

---

## Step 9 — TLS: Bootstrap First, Real Cert Second

There's a chicken-and-egg: nginx **exits without a cert**, but certbot needs
port 80 free. The resolution (in `roles/app/tasks/bootstrap-cert.yml` +
`roles/ssl`):

```
first deploy            →  temporary self-signed cert  →  stack serves (untrusted but UP)
ssl.yml                 →  stops web, frees :80, certbot standalone, restarts, copies certs
renewal cron (1st/15th) →  certbot renew + post-hook re-copies certs + restarts nginx
```

A marker file (`.bootstrap-selfsigned`) tells the ssl role the current cert is
fake and must be replaced — otherwise it would see "a cert exists" and skip.

---

## Step 10 — CI/CD: Jenkins (auto) + GitHub Actions (manual)

**Files: `Jenkinsfile`, `.github/workflows/deploy.yml`**

### Jenkins — primary pipeline, deploys on every push

Installed natively on the VM by the Ansible `jenkins` role, fully
auto-configured (no wizard): admin user, `dockerhub-credentials`, and the
pipeline job — all via Groovy init scripts. Trigger: `pollSCM` every minute.

```
push → poll(1min) → CLONE → BUILD (compose build) → PUSH (Docker Hub)
                  → DEPLOY locally: sync code, up -d --build (changed containers only)
```

- Credential: `dockerhub-credentials` (Jenkins store, masked in logs)
- Deploy is **local** (same VM) and **zero-downtime**: no `down`, no
  `--no-cache` — only containers whose image changed get recreated; mongo &
  monitoring keep running
- Build-stage gotcha: the workspace is a bare git clone with **no `.env`**, so
  `docker compose build` needs a throwaway env file for the fail-fast
  interpolation guards (placeholders never reach a container)

### GitHub Actions — manual, rollback-friendly

`workflow_dispatch` only — **deliberately not on push** (Jenkins already deploys
on push; both would deploy twice). Differences:

- Builds + pushes images with **`latest` AND `:<commit-sha>` tags** → rollback
  to an exact commit is one `docker compose pull` away
- Deploys over SSH to the EC2: `compose pull && compose up -d --force-recreate`

### Registry secrets

| Where | Secret |
|-------|--------|
| Jenkins | `dockerhub-credentials` (user + token) |
| GitHub repo secrets | `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN`, `VM_HOST`, `VM_SSH_KEY` |

---

## Step 11 — DNS: Point the Domain at the Server

The zone lives on **Cloudflare** (proxied — hides the origin IP, adds CDN):
A record `<domain>` → the instance's **Elastic IP**.

The operational lesson this project paid for: **when the instance/EIP changes,
the site returns Cloudflare 521** (edge can't reach origin) — every port times
out and no amount of re-deploying fixes it. First diagnostic move when the site
is down: `curl -I https://<domain>` → `521` = DNS/origin mismatch, not an app
bug. Update the A record in the Cloudflare dashboard (Route53 module exists in
Terraform if the zone ever moves there — `dns_provider`).

---

## Step 12 — Go-Live Checklist

```bash
# TLS + redirect
curl -I http://<domain>          # 301 → https
curl -I https://<domain>         # 200, valid cert

# API through the full chain
curl https://<domain>/api/courses

# Monitoring (via SSH tunnel)
ssh -L 9090:localhost:9090 ubuntu@<ip>   # → http://localhost:9090
ssh -L 3001:localhost:3001 ubuntu@<ip>   # → Grafana, check the 4 dashboards

# Alerts loaded
# Prometheus → Status → Rules: 26 rules across 4 groups, 0 errors

# CI/CD
git commit --allow-empty -m "deploy test" && git push
# → Jenkins build green within a minute, containers recreated, site up

# Backups
ls /home/<user>/<app>/backups/           # daily mongo dumps, 7-day retention
# + DLM snapshots (daily, 30-day retention) in AWS
```

---

## Step 13 — Day-2 Operations

| Task | How |
|------|-----|
| Ship a change | `git push` — Jenkins deploys automatically (zero downtime) |
| Rollback | Deploy the Actions workflow at an old commit, or retag the SHA image |
| Watch the site | Grafana dashboards (tunnel) / Alertmanager |
| Restore data | `mongo_data` volume + `backups/` dumps + DLM snapshots |
| Rebuild a lost server | `terraform apply` → `ansible-playbook site.yml` → DNS — everything is code |
| Config change (nginx) | Rebuild web image (`up -d --build web`) — it's baked in |
| Config change (monitoring) | Edit mounted file → restart the container |

---

## The Payoff

What started as two folders now has: reproducible infra (Terraform),
idempotent config (Ansible), isolated runtime (Docker), one entry point
(nginx), observability with alerts (Prometheus/Grafana), hands-off deploys
(Jenkins), escape hatch + rollback (GitHub Actions), TLS with auto-renewal
(certbot), and backups by policy (DLM + cron). A new engineer can rebuild the
whole platform from this repository alone.

**Related docs:** `ARCHITECTURE.md` (system design) · `DEPLOYMENT.md` (commands)
· `MONITORING.md` (observability deep-dive) · `terraform/README.md` ·
`ansible/README.md` · `monitoring/README.md`
