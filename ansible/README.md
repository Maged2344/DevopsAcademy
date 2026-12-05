# Ansible Configuration Management — DevOps Academy

Automated server configuration and application deployment using Ansible — from initial server setup (packages, hardening, Docker) to full application deployment with SSL, monitoring, and automated backups.

> **⚠️ Current status:** Production on AWS is deployed and managed manually (see `DEPLOYMENT.md`). Ansible is maintained as the automation layer — **review the notes below before running it against the live server**, because the live server already has certbot renewal hooks and Docker running.

---

## How it works

```
┌─────────────────────────────────────────────┐
│        Ansible Control Node (your machine)  │
│   ansible-playbook playbooks/<concern>.yml  │
└──────────────────┬──────────────────────────┘
                   │ SSH (key: ~/.ssh/id_ed25519)
                   ▼
┌─────────────────────────────────────────────┐
│   AWS EC2 ubuntu@<EIP>                       │
│   (EIP from `terraform output public_ip`)   │
│                                             │
│  Roles run in order:                        │
│  1. common    — packages, swap, UFW,        │
│                 fail2ban, sysctl, user      │
│  2. docker    — Docker Engine + Compose,    │
│                 daemon config, prune cron   │
│  3. app       — clone repo, .env,           │
│                 docker compose up, backups  │
│  4. ssl       — certbot + renewal hooks     │
│  5. monitoring— Prometheus/Grafana config   │
│  6. jenkins   — CI/CD server on this VM,    │
│                 served at /jenkins/         │
└─────────────────────────────────────────────┘
```

---

## Directory Structure — what every file does

```
ansible/
├── ansible.cfg                     # Ansible behavior: inventory path, SSH user (ubuntu),
│                                   #   sudo escalation, pipelining, logging
├── requirements.yml                # Galaxy collections needed (community.docker, etc.)
│
├── inventory/
│   ├── hosts.yml                   # Target servers: production = AWS EC2 (EIP
│                                   #   from terraform output, or $SERVER_IP env)
│   └── group_vars/
│       └── main.yml                  # ALL variables (secrets in plaintext):
│                                   #   app name/paths, domain, Docker, SSL,
│                                   #   monitoring, jwt_secret, grafana password,
│                                   #   SMTP, firewall ports, timezone, packages
│
├── playbooks/
│   ├── site.yml                    # OPTIONAL: all five concerns in one command
│   ├── setup.yml                   # Server prep only: common + docker (no app)
│   ├── deploy.yml                  # App only: git pull + compose build/up + health check
│   ├── ssl.yml                     # TLS only: Let's Encrypt cert + renewal (after deploy)
│   ├── monitoring.yml              # Monitoring config only (prometheus.yml, alerts, Grafana)
│   └── jenkins.yml                 # Jenkins only (native install, runs as app user)
│
└── roles/
    ├── common/                     # System preparation & hardening
    │   ├── tasks/main.yml          #   timezone, apt update/upgrade, packages, swap file,
    │   │                           #   UFW firewall, fail2ban, sysctl tuning, limits,
    │   │                           #   app user
    │   └── handlers/main.yml       #   restart fail2ban (only when its config changes)
    │
    ├── docker/                     # Docker Engine installation
    │   ├── tasks/main.yml          #   remove old docker, add official repo, install
    │   │                           #   docker-ce + compose plugin, daemon.json (log
    │   │                           #   rotation, overlay2, live-restore), prune cron
    │   └── handlers/main.yml       #   restart docker (only when daemon.json changes)
    │
    ├── app/                        # Application deployment
    │   ├── tasks/main.yml          #   app dir, git clone, .env generation, data dirs,
    │   │                           #   docker compose build+up, health check,
    │   │                           #   MongoDB backup script + daily cron
    │   └── templates/env.j2        #   .env template (JWT_SECRET, SMTP, Grafana creds)
    │
    ├── ssl/                        # Let's Encrypt certificates
    │   └── tasks/main.yml          #   install certbot, issue cert (standalone), renewal
    │                               #   hook + cron, copy certs, restart web container
    │
    ├── monitoring/                 # Prometheus + Grafana configuration
    │   ├── tasks/main.yml          #   monitoring dirs, prometheus.yml + alerts.yml,
    │   │                           #   Grafana datasource + dashboard provisioning
    │   ├── handlers/main.yml       #   restart prometheus container on config change
    │   └── templates/
    │       ├── prometheus.yml.j2   #   scrape targets (backend, exporters)
    │       └── alerts.yml.j2       #   alert rules
    │
    └── jenkins/                    # Jenkins CI/CD server on the same VM
        ├── tasks/main.yml          #   Java 21 + apt repo + jenkins package,
        │                           #   runs as app user, --prefix=/jenkins,
        │                           #   systemd service, health check
        └── handlers/main.yml       #   restart jenkins on config change
```

---

## Quick Start

```bash
# 1. Install Ansible + required collections
pip install ansible
cd ansible
ansible-galaxy install -r requirements.yml

# 2. Point at the AWS server (already the default in inventory/hosts.yml)
#    production → ubuntu@<EIP> with ~/.ssh/id_ed25519
#    (export SERVER_IP=<EIP> to override — see DEPLOYMENT.md Step 2)

# 3. Test connectivity
ansible all -m ping

# 4. Run (one playbook per concern, in this order on a fresh server)
ansible-playbook playbooks/setup.yml       # server prep only (packages + Docker)
ansible-playbook playbooks/deploy.yml      # app update only
ansible-playbook playbooks/ssl.yml         # TLS only (Let's Encrypt + renewal)
ansible-playbook playbooks/monitoring.yml  # monitoring config only
ansible-playbook playbooks/jenkins.yml     # Jenkins only
ansible-playbook playbooks/site.yml        # optional: all of the above in one command
```

---

## Playbooks

| Playbook | What it does | When to use |
|----------|--------------|-------------|
| `setup.yml` | Runs **common + docker only**, then verifies Docker/Compose/UFW. | Prepare a fresh server without deploying the app |
| `deploy.yml` | App only: `git pull` the latest `main`, `docker compose build + up` (recreate all), waits for HTTP health on port 80, shows container status. | Regular code deployments |
| `ssl.yml` | TLS only: installs certbot, swaps the self-signed bootstrap for the real Let's Encrypt cert, cert copy, renewal hook + cron. | After deploy.yml on a fresh server; re-run after a DNS fix |
| `monitoring.yml` | Monitoring config only: renders prometheus.yml + alerts, Grafana datasource/dashboard provisioning, verifies containers. | Changing scrape targets/alert rules; containers themselves come from the compose stack |
| `jenkins.yml` | Jenkins only: Java + apt repo + Jenkins (native, runs as `ubuntu` with `/jenkins` prefix), waits for the UI. | First Jenkins install or re-aligning a drifted one |
| `site.yml` | **Optional all-in-one**: runs all five concerns in the order above (common → docker → app → ssl → monitoring → jenkins). Prints target info before and a deployment summary after. | When you prefer one command over five |

Tags available per role: `common`, `docker`, `app`, `ssl`, `monitoring`, `jenkins` — e.g.:

```bash
ansible-playbook playbooks/site.yml --tags "docker,app"   # only those roles
ansible-playbook playbooks/site.yml --skip-tags "monitoring"
```

---

## Roles in detail

### `common` — system preparation & hardening
- Sets the timezone (`Africa/Cairo`), updates/upgrades apt packages, installs system tools
- Creates a **2 GB swap file** (only if missing) and persists it in `/etc/fstab`
- Configures **UFW**: deny incoming / allow outgoing, opens ports 22, 80, 443 (+ 8080, 9090, 3001 for Jenkins/monitoring), enables the firewall
- Configures **fail2ban** (SSH jail: 3 retries → 2h ban) with a restart handler
- **Sysctl tuning**: `vm.swappiness=10`, `somaxconn`, `tcp_max_syn_backlog`, `fs.file-max`
- Raises **file/process limits** in `/etc/security/limits.d/99-custom.conf`
- Ensures the `ubuntu` app user exists

### `docker` — Docker Engine
- Removes distro Docker packages, installs Docker's official apt repo
- Installs `docker-ce`, CLI, buildx, and the **compose plugin** (so `docker compose` works)
- Adds the app user to the `docker` group (no sudo needed for docker)
- Writes `/etc/docker/daemon.json`: log rotation (10 MB × 3), `overlay2`, `live-restore` — triggers a docker restart via handler when changed
- Creates a **daily prune cron** (03:00) removing unused images/containers older than 7 days

### `app` — application deployment
- Creates `/home/ubuntu/devopsacademy` and clones the GitHub repo (`main`)
- Generates `.env` from `templates/env.j2` (Mongo URI, JWT secret, SMTP, Grafana creds) with mode `0600`
- Creates data dirs (`data/mongo`, `data/prometheus`, `data/grafana`, `backups`)
- Builds images and starts the compose stack via `community.docker.docker_compose_v2`
- Waits for HTTP health on port 80 (10 retries × 5s)
- Installs a **MongoDB backup script** + daily cron (02:00) keeping 7 days of backups

### `ssl` — Let's Encrypt
- Installs certbot, checks if a cert exists
- If missing: stops the web container (frees port 80), issues the cert standalone, restarts the container
- Copies cert + key into `{{ ssl_dir }}` and creates a renewal post-hook that re-copies and restarts nginx
- Sets a renewal cron (1st & 15th, 04:00)

### `monitoring` — Prometheus + Grafana config
- Creates the monitoring directory tree
- Renders `prometheus.yml` (scrape targets: backend, node/nginx/mongodb exporters) and `alerts.yml`
- Provisions Grafana's Prometheus datasource and dashboard provider automatically

### `jenkins` — CI/CD server on the same VM
- Installs **Java 21** + the official Jenkins apt repo + the `jenkins` package
- Runs Jenkins **as the app user (`ubuntu`)** — so the existing `Jenkinsfile` works as-is (docker commands + writes into `{{ app_dir }}` need no sudo and no permission fixes)
- Starts it with `--prefix=/jenkins` — the UI is served by nginx at **`https://<domain>/jenkins/`** (nginx proxies to the host's port 8080 via `host.docker.internal`, set in docker-compose's `extra_hosts`)
- Port 8080 is NOT opened in the AWS SG — the only path in is nginx on 443
- Waits for the UI and points you at the initial admin password (`/var/lib/jenkins/secrets/initialAdminPassword`)

---

## Key variables (`inventory/group_vars/all/main.yml`)

| Variable | Default | Purpose |
|----------|---------|---------|
| `app_dir` | `/home/ubuntu/devopsacademy` | Where the app lives |
| `domain_name` | `devopsacademy.cloud-stacks.com` | TLS + URLs |
| `git_repo` / `git_branch` | GitHub repo / `main` | What gets cloned |
| `ssl_enabled` | `true` | Run the ssl role |
| `ssl_email` | `admin@devopsacademy...` | Let's Encrypt account email |
| `jenkins_enabled` | `true` | Run the jenkins role |
| `jenkins_http_port` | `8080` | Jenkins on the host (proxied via nginx /jenkins/) |
| `firewall_allowed_ports` | 22, 80, 443, 8080, 9090, 3001 | UFW rules |
| `timezone` | `Africa/Cairo` | Server timezone |
| `swap_size` | `2G` | Swap file size |

### Secrets

Secret values (`jwt_secret`, `grafana_admin_password`, `smtp_user`, `smtp_pass`) live directly in `main.yml`, committed in **plaintext** by choice — do not make this repo public as-is. The `app` role renders them into the server's `.env` (mode 0600). Override any per-run with `--extra-vars`, e.g. `ansible-playbook playbooks/site.yml -e "jwt_secret=<value>"`.

---

## ⚠️ Important notes before running against the live AWS server

1. **SSL overlap** — the live server already has certbot installed with renewal hooks (`pre_hook`/`post_hook` in the renewal conf + a deploy hook that reloads nginx). The `ssl` role would add a second renewal mechanism (cron + its own hook). If you adopt Ansible fully, remove one of the two.
2. **Cert path** — the `ssl` role copies certs to `{{ ssl_dir }}` (`~/devopsacademy/ssl/`) but the live docker-compose mounts `/etc/letsencrypt` directly. Align one or the other.
3. **UFW vs security group** — the AWS security group already blocks everything except 22/80/443. Enabling UFW is defense-in-depth, but keep port 22 allowed *before* enabling it or you can lock yourself out.
4. **Prune cron** — `docker system prune -af --volumes` only removes resources unused for 7+ days; named volumes in use (mongo_data, prometheus_data) are safe, but be aware `--volumes` is included.
5. **Idempotency** — all roles are idempotent; re-running any playbook is safe.
6. **WSL / world-writable directory** — if you run from a WSL-mounted path and Ansible warns *"world writable directory … ignoring it as an ansible.cfg source"*, it silently ignores `ansible.cfg` (and then can't find `roles/`). Run with an explicit config: `ANSIBLE_CONFIG=$PWD/ansible.cfg ansible-playbook playbooks/site.yml`, or `chmod 755` the directory.
