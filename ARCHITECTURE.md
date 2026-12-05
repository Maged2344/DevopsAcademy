# DevOps Architecture - DevOps Academy

Infrastructure, automation, and operations architecture of the DevOps Academy platform.

> This document covers the **DevOps layer only**: IaC, configuration management, CI/CD,
> containerization, networking, monitoring, security, and backups.
> For the application internals (API, data models, frontend) see `API.md`.

---

## Infrastructure Overview

```
                        ┌────────────────────────────────┐
                        │   Developer (git push main)    │
                        └───────────────┬────────────────┘
                                        │
                        ┌───────────────▼────────────────┐
                        │        GitHub Repository       │
                        └───────┬───────────────┬────────┘
                                │               │
                 pollSCM (1min) │               │ manual (workflow_dispatch)
                   ┌────────────▼───┐   ┌───────▼────────────┐
                   │    Jenkins     │   │   GitHub Actions   │
                   │ (native on VM) │   │  (GitHub runners)  │
                   └────────┬───────┘   └────────┬───────────┘
                            │  build & push      │ build & push
                            └─────────┬──────────┘
                                      ▼
                        ┌─────────────────────────┐
                        │  Docker Hub             │
                        │  magedmohamed/          │
                        │  devopsacademy-web      │
                        │  devopsacademy-backend  │
                        └────────────┬────────────┘
                                     │ deploy (compose up)
        ┌────────────────────────────▼─────────────────────────────┐
        │                AWS EC2 (us-east-2, t3.large)             │
        │  ┌────────────────────────────────────────────────────┐  │
        │  │                 Docker Compose Stack               │  │
        │  │                                                    │  │
        │  │   web (nginx) ──► backend (Node.js) ──► mongo      │  │
        │  │      │                                             │  │
        │  │   Monitoring: prometheus, grafana, alertmanager,   │  │
        │  │   node-exporter, nginx-exporter, mongodb-exporter, │  │
        │  │   cadvisor                                         │  │
        │  └────────────────────────────────────────────────────┘  │
        │  Jenkins (native, :8080)   EBS 100GB gp3 (encrypted)     │
        └────────────────────────────┬─────────────────────────────┘
                                     │
                    ┌────────────────▼────────────────┐
                    │   Cloudflare (proxied, Full)    │
                    │   devopsacademy.cloud-stacks.com│
                    └────────────────┬────────────────┘
                                     │
                              Internet / Users
```

**Provisioning chain:** Terraform creates the AWS resources → Ansible configures the
OS, Docker, app, SSL, and Jenkins → Jenkins/GitHub Actions ship every commit.

---

## Technology Stack (DevOps Layer)

| Concern | Tool | Notes |
|---------|------|-------|
| IaC / Provisioning | Terraform (AWS provider v5) | VPC, EC2, EBS, backups, DNS |
| Configuration Mgmt | Ansible | 5 roles: common, docker, app, ssl, jenkins |
| Containerization | Docker + Docker Compose | 10-service production stack |
| CI/CD #1 | Jenkins (LTS, native on VM) | Auto-deploys on push (pollSCM 1 min) |
| CI/CD #2 | GitHub Actions | Manual deploys (workflow_dispatch) |
| Registry | Docker Hub (`magedmohamed/*`) | `latest` + commit-SHA tags |
| Web / Proxy | Nginx (nginx:alpine) | TLS termination, routing, static site |
| TLS | Let's Encrypt + certbot | Standalone mode, renewal cron |
| DNS / CDN | Cloudflare | Proxied, zone owner (Route53 provisioned but inactive) |
| Monitoring | Prometheus + Grafana + Alertmanager | 15s scrape, 26 alerts / 4 groups |
| Exporters | node, nginx, mongodb, cAdvisor | Host, web, DB, and container metrics |
| Testing | Playwright (e2e) + API smoke tests | Chromium / Firefox / WebKit |

---

## Repository Structure (DevOps)

```
DevopsAcademy/
├── terraform/              # IaC — AWS infrastructure
│   ├── main.tf             # Root module wiring 4 sub-modules
│   ├── modules/
│   │   ├── networking/     # VPC, subnet, IGW, route table, security group
│   │   ├── compute/        # EC2, key pair, Elastic IP, user_data
│   │   ├── storage/        # Encrypted EBS + DLM snapshot policy
│   │   └── dns/            # Route53 (inactive — Cloudflare owns the zone)
│   ├── scripts/user_data.sh# cloud-init: Docker install on first boot
│   └── environments/       # Per-cloud tfvars
│
├── ansible/                # Configuration management
│   ├── roles/              # common, docker, app, ssl, jenkins
│   ├── playbooks/          # site, setup, deploy, ssl, jenkins
│   └── inventory/          # hosts + group_vars (secrets gitignored)
│
├── docker-compose.yml      # Production stack — 10 services
├── Jenkinsfile             # Jenkins CI/CD pipeline
├── .github/workflows/      # GitHub Actions pipeline (manual)
├── nginx/nginx.conf        # Reverse proxy config (baked into web image)
├── monitoring/             # Prometheus, alerts, Alertmanager, Grafana provisioning
├── tests/                  # Playwright e2e + API smoke tests
└── certs/                  # TLS certificates (local dev copies)
```

---

## Provisioning Layer — Terraform (AWS)

The root module composes four modules. Everything is tagged
(`project=devops-academy`, `environment=production`, `managed_by=terraform`).

### Module 1 — Networking

| Resource | Value |
|----------|-------|
| VPC CIDR | `10.0.0.0/16` |
| Subnet | `10.0.1.0/24` (public) |
| Internet Gateway + route table | `0.0.0.0/0` → IGW |
| Security Group ingress | SSH (22), HTTP (80), HTTPS (443) |

### Module 2 — Compute

| Resource | Value |
|----------|-------|
| Instance | EC2 `t3.large`, Ubuntu 24.04 LTS |
| Elastic IP | Static public IP (A record target) |
| SSH access | Key pair injected from `ssh_public_key` var |
| First boot | `user_data.sh` (cloud-init) installs Docker + Compose, prepares data dirs |

### Module 3 — Storage & Backups

| Resource | Value |
|----------|-------|
| Extra volume | 100 GB EBS gp3, **encrypted** |
| Backups | DLM (Data Lifecycle Manager) — daily snapshots, **30-day retention** |

### Module 4 — DNS

The Route53 module in `main.tf` is **commented out** — DNS is managed by
**Cloudflare** (the `cloud-stacks.com` zone lives there, proxied A record
updated in the dashboard). Terraform creates no DNS resources; the module
directory (`modules/dns/`) is kept for reference. To re-enable Route53:
uncomment the module in `main.tf` + the `dns_records` output in `outputs.tf`,
and set `dns_provider = "route53"`.

State is local (`terraform.tfstate`, gitignored) — see `terraform/backend.tf.example`
for remote-state options. Full docs: `terraform/README.md`.

---

## Configuration Layer — Ansible

Five idempotent roles, executed in order by `playbooks/site.yml` (or individually):

| # | Role | What it configures |
|---|------|--------------------|
| 1 | `common` | System packages, **2G swapfile**, UFW firewall, **fail2ban**, sysctl tuning, file limits, `ubuntu` app user |
| 2 | `docker` | Docker Engine + Compose plugin, `daemon.json`, **image-prune cron** |
| 3 | `app` | Clone repo, render `.env` (template), `docker compose up`, health check, backups |
| 4 | `ssl` | certbot + Let's Encrypt cert issuance & **auto-renewal** (cron: 1st & 15th monthly, 04:00) |
| 5 | `jenkins` | Native Jenkins LTS install + full auto-configuration |

### Playbooks

| Playbook | Purpose |
|----------|---------|
| `site.yml` | All-in-one: all 5 roles, tagged for selective runs |
| `setup.yml` | Fresh-server bootstrap only (common + docker, no app) |
| `deploy.yml` | App-only deploy: git pull → TLS bootstrap → render `.env` → compose build/up → HTTP health check |
| `ssl.yml` | TLS only: upgrade the bootstrap self-signed cert to a real Let's Encrypt cert |
| `jenkins.yml` | CI/CD server only |

### SSL lifecycle

```
app role (first deploy)          ssl playbook                     renewal cron
─────────────────────            ───────────────────────          ───────────────
self-signed bootstrap cert  ──►  stops web (frees :80)       ──►  certbot renew
(stack keeps serving)            standalone certbot issuance      post-hook: copy
                                 restarts web                     certs + restart
                                 copies fullchain/privkey         nginx container
```

### Jenkins role automation

Jenkins is installed **natively via apt (not containerized)** and fully
auto-configured through Groovy init scripts — no setup wizard:

| Init script | Configures |
|-------------|-----------|
| `01-security.groovy.j2` | Admin user, wizard disabled |
| `02-credentials.groovy.j2` | `dockerhub-credentials` (Docker Hub user + token) |
| `03-pipeline-job.groovy.j2` | The pipeline job (Jenkinsfile from GitHub) |

A systemd drop-in runs Jenkins as the `ubuntu` user with a `/jenkins` URL prefix
(reachable through the nginx reverse proxy on :8080).

---

## Containerization Layer — Docker Compose

10 services in one compose file:

```
 Application (3)                      Monitoring (6)               Alerting (1)
 ─────────────────                    ──────────────               ────────────
 web          nginx:alpine            prometheus        :9090      alertmanager :9093
 backend      node:20-alpine          grafana           :3000
 mongo        mongo:7                 node-exporter     :9100
                                      nginx-exporter    :9113
                                      mongodb-exporter  :9216
                                      cadvisor          :8080
```

### Image strategy

| Image | Build | Registry tag |
|-------|-------|--------------|
| `devopsacademy-web` | repo root context + `frontend/Dockerfile` — site files **and nginx.conf baked in** | `:latest` (+ `:sha` via Actions) |
| `devopsacademy-backend` | `./backend` context | `:latest` (+ `:sha` via Actions) |

> Because `nginx.conf` is baked into the web image, proxy/config changes require a
> rebuild: `docker compose up -d --build web`. Monitoring configs, by contrast, are
> **mounted read-only** — a container restart is enough.

### Persistence (named volumes)

| Volume | Content |
|--------|---------|
| `mongo_data` | Database files — never delete without backup |
| `prometheus_data` | 30 days of time-series |
| `grafana_data` | Dashboards, users, API keys |

### Secrets & environment

- Secrets live in `.env` next to `docker-compose.yml` (**gitignored**, template: `.env.example`)
- Compose **fails fast** without required vars: `JWT_SECRET`, `GRAFANA_PASS`
- Optional: `SMTP_*` (email), `ADMIN_USERNAME/PASSWORD` (admin seed), `TLS_CERT_DIR` (certs)
- On the server, Ansible renders `.env` from `roles/app/templates/env.j2`

---

## CI/CD Architecture

Two pipelines exist **by design**: Jenkins auto-deploys every push (polls every
minute), so the GitHub Actions workflow is **manual-only** (`workflow_dispatch`) —
otherwise every commit would deploy twice.

### Pipeline 1 — Jenkins (primary, push-triggered)

```
 git push main
     │ pollSCM (every minute)
     ▼
 ┌──────────────────────── Jenkins on EC2 ────────────────────────┐
 │ 1. CLONE   git checkout main from GitHub                       │
 │ 2. BUILD   docker compose build   (layer cache)                │
 │ 3. PUSH    Docker Hub login (Jenkins credentials)              │
 │            push web + backend :latest     [retry ×3]           │
 │ 4. DEPLOY  local deploy into /home/ubuntu/devopsacademy:       │
 │            sync code (stack stays UP — no down)                │
 │            up -d --build → recreate ONLY changed containers    │
 │            (web + backend; mongo & monitoring keep running)    │
 │            image prune                                         │
 └─────────────────────────────────────────────────────────────────┘
```

- Secrets: `dockerhub-credentials` (masked in logs), injected via `credentials()`
- Deploy is **local** (same VM Jenkins runs on) — no SSH hop
- Cleanup preserves `.env`, `ssl/`, and Docker volumes — secrets & data survive deploys

### Pipeline 2 — GitHub Actions (manual, rollback-friendly)

```
 Run workflow (manual)
     ▼
 ubuntu-latest runner
     1. checkout
     2. Docker Hub login (repo secrets)
     3. build & push web     :latest + :<commit-sha>
     4. build & push backend :latest + :<commit-sha>
     5. SSH → EC2 (appleboy/ssh-action):
          docker compose pull
          docker compose up -d --force-recreate
          docker image prune -f
```

- Secrets: `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN`, `VM_HOST`, `VM_SSH_KEY`
- The **commit-SHA tags** enable exact-commit rollback via Docker Hub

### Deployment methods summary

| Method | Trigger | Image source | Use case |
|--------|---------|--------------|----------|
| Jenkins | automatic (push) | builds locally | day-to-day deploys |
| GitHub Actions | manual | pulls from Docker Hub | scripted deploys, rollback to a SHA |
| Ansible `deploy.yml` | manual | builds locally | re-deploy / server re-sync |
| `docker compose` on VM | manual | — | emergency fixes |

---

## Network & Traffic Architecture

### External path

```
 User (HTTPS)
    │
 Cloudflare (proxied, Full strict)          ← CDN/cache + origin IP masking
    │
 EC2 Security Group (80, 443, 22 open)      ← Terraform-managed
    │
 Nginx container (:443, TLSv1.2/1.3, HTTP/2)
    ├── /            → static site (baked into image)
    ├── /api/*       → backend:3000
    ├── /grafana/    → grafana:3000  (sub-path mode)
    ├── /jenkins/    → host :8080    (via host.docker.internal)
    └── /nginx_status→ exporter only (ACL: private ranges)
    │
 :80 → 301 redirect to HTTPS (also serves ACME challenges during renewals)
```

### Internal Docker network segmentation

```
 compose default network (all 10 services resolve via Docker DNS)
   web ──► backend ──► mongo
   nginx-exporter ──► web (:80/nginx_status)
   mongodb-exporter ──► mongo
   prometheus ──► all exporters + backend:3000/metrics
```

### Loopback-only management ports

All admin interfaces bind to `127.0.0.1` — **never exposed to the internet**.
Access is via SSH tunnel:

| Service | Host binding | Access |
|---------|--------------|--------|
| Prometheus | `127.0.0.1:9090` | `ssh -L 9090:localhost:9090 ubuntu@<ip>` |
| Grafana (direct) | `127.0.0.1:3001` | SSH tunnel — or via `https://…/grafana/` |
| Alertmanager | `127.0.0.1:9093` | SSH tunnel |
| cAdvisor | `127.0.0.1:8081` | SSH tunnel |
| Jenkins | host `:8080` | via nginx `/jenkins/` |

---

## Monitoring & Observability Architecture

```
                     ┌────────────── scrape every 15s ──────────────┐
                     │                                              │
   backend:3000/metrics ── app metrics (prom-client)                 │
   node-exporter:9100   ── host metrics (mounts /proc,/sys,/ ro)     │
   nginx-exporter:9113  ── nginx stub_status counters                ▼
   mongodb-exporter:9216── mongo stats (--collect-all)      ┌─────────────────┐
   cadvisor:8080        ── per-container stats (privileged) │   Prometheus    │
                                                                │ 30d retention   │
                                                                │ alert rules x26 │
                                                                └───────┬─────────┘
                                              fired alerts (15s eval)   │
                                                                        ▼
   Grafana (:3000 ◄── nginx /grafana/)                    ┌─────────────────────┐
   └─ auto-provisioned: 1 datasource                      │    Alertmanager     │
      + 4 dashboards (provisioning/)                      │ groups/routes/inhib │
                                                        └─────────────────────┘
```

### Scrape targets (7 jobs)

`prometheus` (self) · `node-exporter` · `backend` · `nginx` · `mongodb` · `cadvisor` ·
`manar-app-backend` *(known leftover — service not deployed, job shows DOWN)*

### Alert rules — 26 alerts, 4 groups

| Group | Source | Coverage |
|-------|--------|----------|
| `vm_alerts` (12) | node-exporter | CPU (warn 80% / crit 95%), memory (85/95%), disk >85%, **predictive disk-full-in-24h** (`predict_linear`), network >100MB/s, disk I/O, load average, swap, failed systemd units |
| `app_alerts` (8) | backend / exporters | service `up` checks (backend/nginx/mongo), p95 latency >2s, 5xx >5%, 4xx >25%, zero-traffic, >500 connections |
| `container_alerts` (4) | cAdvisor | container CPU >80%, memory >85% of limit, **crash loop** (>3 restarts/15min), container killed |
| `mongodb_alerts` (3) | mongodb-exporter | >100 connections, >1000 qps, replication lag >10s |

Severities: `warning` (repeat 4h) and `critical` (repeat 1h, silences warnings).
Alertmanager receivers are currently placeholders — no notifications wired yet.

### Dashboards (Grafana provisioning)

Auto-provisioned datasource + 4 dashboards from
`monitoring/grafana/provisioning/dashboards/json/`:
`devopsacademy-dashboard`, `vm-system-dashboard`, `app-business-dashboard`,
`manarapp-dashboard`. Full docs: `monitoring/README.md`.

---

## Security Architecture (DevOps Controls)

| Layer | Controls |
|-------|----------|
| Cloud | SG limited to 22/80/443; Elastic IP; encrypted EBS |
| OS | **UFW** firewall, **fail2ban** brute-force protection, sysctl hardening, swap, non-root `ubuntu` app user |
| Transport | TLS 1.2/1.3 only, HSTS (1 year), HTTP→HTTPS 301, Let's Encrypt auto-renewal |
| Edge | Cloudflare proxied (origin IP masked), security headers (X-Frame-Options, nosniff, XSS) |
| Containers | Monitoring UIs loopback-only; `/nginx_status` restricted to private ranges; no DB ports published |
| Secrets | `.env` gitignored (fail-fast required vars); Jenkins credential store; GitHub encrypted secrets; Ansible secrets gitignored |
| CI/CD | Least-privilege creds per pipeline; passwords masked in logs; deploy cleanup preserves secrets/certs |

---

## Backup & Disaster Recovery

| Asset | Strategy |
|-------|----------|
| EC2 disk | **DLM daily snapshots**, 30-day retention (Terraform `storage` module) |
| MongoDB | `mongo_data` named volume + app-role backup tasks (daily) |
| Configs | Everything in git (compose, nginx, monitoring, IaC) — reproducible from scratch |
| TLS certs | Renewable via certbot cron; infrastructure-level recovery is a re-run away |

**Recovery model:** the whole stack is code — Terraform re-provisions AWS,
Ansible reconfigures the server, Compose re-creates containers, named volumes
(or snapshots) restore data. RTO ≈ provisioning + deploy time; RPO ≈ 24h (DLM cadence).

---

## Testing Architecture

| Suite | Tool | Scope |
|-------|------|-------|
| `tests/e2e/*.spec.ts` | Playwright | Pages, auth, buttons, bugs — incl. **`infrastructure.spec.ts`** (infra-level checks) |
| `tests/api-smoke.js` | Node script | API smoke checks |
| Browsers | Chromium / Firefox / WebKit | Cross-browser matrix; retries ×2 in CI; trace/screenshot/video on failure |

Runs against `BASE_URL` (defaults to production). Currently executed manually —
not yet wired into the pipelines.

---

## Known Trade-offs / Roadmap

- **Single EC2 instance** — no HA; scaling path: ALB + multiple instances, MongoDB replica set
- **Local Terraform state** — migrate to S3 + DynamoDB locking (see `backend.tf.example`)
- **Alertmanager receivers empty** — wire Slack/email/PagerDuty
- **Security group allows 0.0.0.0/0 on SSH** — restrict to a bastion/office IP
- **Stale scrape job** (`manar-app-backend`) — remove from `prometheus.yml`
- **Tests not in CI** — add a Playwright stage before the deploy stages
- **nginx.conf baked into image** — consider volume-mounting for config-only changes

---

**Last Updated:** December 2026
**Version:** 2.0 (DevOps-focused rewrite)
