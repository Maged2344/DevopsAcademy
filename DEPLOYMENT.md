# DevOps Academy - Deployment Guide (AWS)

Complete guide to deploying, configuring, and operating the DevOps Academy platform on AWS.

**Live Site:** https://devopsacademy.cloud-stacks.com

---

## Table of Contents

1. [System Architecture](#system-architecture)
2. [Current Production Environment](#current-production-environment)
3. [Prerequisites](#prerequisites)
4. [Infrastructure Deployment (Terraform)](#infrastructure-deployment-terraform)
5. [Application Deployment](#application-deployment)
6. [SSL/TLS Configuration](#ssltls-configuration)
7. [Monitoring Stack](#monitoring-stack)
8. [CI/CD Pipeline](#cicd-pipeline)
9. [Database Management](#database-management)
10. [Troubleshooting](#troubleshooting)
11. [Maintenance](#maintenance)

---

## System Architecture

```
                    ┌──────────────────────────────┐
                    │   Cloudflare DNS (proxied)   │
                    │ devopsacademy.cloud-stacks…  │
                    │  TLS termination at the edge │
                    └────────────┬─────────────────┘
                                 │
                    ┌────────────▼─────────────────┐
                    │  AWS EC2 (Ubuntu 24.04)      │
                    │  Elastic IP: 3.140.157.247   │
                    │  Region: us-east-2           │
                    └────────────┬─────────────────┘
                                 │
      ┌──────────────────────────┼──────────────────────────┐
      │                          │                          │
      ▼                          ▼                          ▼
┌─────────────┐         ┌──────────────┐         ┌──────────────────┐
│   Nginx     │         │   Backend    │         │     MongoDB      │
│  :80 → 301  │────────▶│  (Node.js)   │────────▶│    (mongo:7)     │
│  :443 (TLS) │         │  :3000       │         │    :27017        │
└─────────────┘         └──────────────┘         └──────────────────┘
      │                        │
      │                        └─► Prometheus, Grafana, exporters, cAdvisor
      │
      └─► Let's Encrypt certs (certbot, auto-renewed)
```

**Traffic flow:** Browser → Cloudflare (edge TLS, proxied) → EC2 nginx :443 (Let's Encrypt) → backend :3000 → MongoDB.

**Security group:** inbound 22 (SSH), 80 (HTTP), 443 (HTTPS). Monitoring ports (9090, 3001, 8081, 9093) are bound inside the instance but blocked externally by the security group.

---

## Current Production Environment

| Property | Value |
|----------|-------|
| Cloud | AWS, region `us-east-2` |
| Instance | EC2 `t3.large` (2 vCPU, 8 GB RAM) |
| OS | Ubuntu 24.04 LTS |
| Public IP | `3.140.157.247` (Elastic IP) |
| SSH user | `ubuntu` (key `~/.ssh/id_ed25519`) |
| Deploy directory | `/home/ubuntu/devopsacademy/` |
| DNS | Cloudflare, A record → `3.140.157.247`, proxied |
| SSL | Let's Encrypt via certbot (origin) + Cloudflare edge TLS (Full strict) |
| Certs path | `/etc/letsencrypt/live/devopsacademy.cloud-stacks.com/` |
| Backups | Daily EBS snapshots (DLM lifecycle policy, 30-day retention) |

### SSH into the server

```bash
ssh -i ~/.ssh/id_ed25519 ubuntu@3.140.157.247
```

---

## Prerequisites

- **Terraform** >= 1.0 (infrastructure)
- **AWS CLI** configured (`aws configure`) with an IAM user that can manage EC2, VPC, EBS, IAM
- **SSH key pair** at `~/.ssh/id_ed25519` (public key is passed to Terraform)
- **Cloudflare account** for the `cloud-stacks.com` zone (DNS record + proxied TLS)

---

## Infrastructure Deployment (Terraform)

All AWS infrastructure is defined in `terraform/`:

```bash
cd terraform
terraform init
export TF_VAR_ssh_public_key="$(cat ~/.ssh/id_ed25519.pub)"
terraform apply
```

Configuration values live in `terraform.tfvars`:

```hcl
cloud_provider = "aws"
region         = "us-east-2"
instance_type  = "large"        # t3.large
disk_size_gb   = 50
allowed_ssh_cidr   = ["0.0.0.0/0"]  # consider restricting to your IP
dns_provider       = "none"         # DNS is managed in Cloudflare
storage_size_gb    = 100
enable_backup      = true
```

**What gets created (14 resources):**

| Resource | Purpose |
|----------|---------|
| VPC + subnet + IGW + route table | Network foundation (10.0.0.0/16) |
| Security group | Ports 22, 80, 443 inbound; all outbound |
| EC2 t3.large (Ubuntu 24.04) | Application server, Docker bootstrapped via user_data |
| SSH key pair | `devops-academy-key` from your public key |
| Elastic IP | Static public IP |
| EBS volume (100 GB gp3) | Persistent data volume, attached at `/dev/sdf` |
| DLM lifecycle policy + IAM role | Daily snapshots, 30-day retention |

**Outputs** after apply: instance ID, public IP, SSH command, VPC/subnet/SG IDs, storage volume ID.

> **Note:** Terraform state is stored locally (`terraform.tfstate`). For team use, configure a remote S3 backend (see `terraform/backend.tf.example`).

---

## Application Deployment

The app runs as a Docker Compose stack (10 services) on the EC2 instance.

### First-time deployment

```bash
# 1. Sync the project to the server
rsync -az -e "ssh -i ~/.ssh/id_ed25519" \
  --exclude ".git" --exclude "node_modules" --exclude "tests" --exclude "terraform" \
  --exclude "ansible" --exclude ".github" --exclude "*.pem" --exclude "*.pdf" \
  /path/to/DevopsAcademy/ ubuntu@3.140.157.247:~/devopsacademy/

# 2. On the server: build and start everything
ssh -i ~/.ssh/id_ed25519 ubuntu@3.140.157.247
cd ~/devopsacademy
docker compose up -d --build
```

### Updating an existing deployment

```bash
# From your machine — sync changed files, then rebuild on the server
rsync -az -e "ssh -i ~/.ssh/id_ed25519" \
  --exclude ".git" --exclude "node_modules" --exclude "terraform" --exclude "*.pem" \
  ./ ubuntu@3.140.157.247:~/devopsacademy/

ssh -i ~/.ssh/id_ed25519 ubuntu@3.140.157.247
cd ~/devopsacademy && docker compose up -d --build
```

> **Note:** The nginx config is baked into the web image at build time — any change to `nginx/nginx.conf` or `docker-compose.yml` requires `docker compose up -d --build web`.

### Verify the deployment

```bash
# On the server
cd ~/devopsacademy && docker compose ps
curl -s -o /dev/null -w "%{http_code}\n" https://localhost/ -k      # 200
curl -s http://localhost/api/courses | head -c 200                  # JSON

# From anywhere
curl -s -o /dev/null -w "%{http_code}\n" https://devopsacademy.cloud-stacks.com/
curl -s https://devopsacademy.cloud-stacks.com/api/courses | head -c 200
```

### Docker services

| Service | Image | Ports | Purpose |
|---------|-------|-------|---------|
| `web` | built from `frontend/Dockerfile` (nginx:alpine) | 80, 443 | Frontend + reverse proxy + TLS |
| `backend` | built from `backend/Dockerfile` (node:20-alpine) | 3000 (internal) | REST API |
| `mongo` | `mongo:7` | 27017 (internal) | Database (volume `mongo_data`) |
| `prometheus` | `prom/prometheus` | 9090 (internal) | Metrics collection |
| `grafana` | `grafana/grafana` | 3000 (internal, via `/grafana/`) | Dashboards |
| `node-exporter` | `prom/node-exporter` | 9100 (internal) | Host metrics |
| `nginx-exporter` | `nginx/nginx-prometheus-exporter` | — | Nginx metrics |
| `mongodb-exporter` | `percona/mongodb_exporter` | — | DB metrics |
| `cadvisor` | `gcr.io/cadvisor/cadvisor` | 8080 (internal) | Container metrics |
| `alertmanager` | `prom/alertmanager` | 9093 (internal) | Alert routing |

---

## SSL/TLS Configuration

SSL is end-to-end: **Cloudflare terminates TLS at the edge** (proxied record, zone mode *Full strict*) and **nginx serves TLS on the origin** with a Let's Encrypt certificate.

### Certificate issuance (one-time, on the server)

```bash
# Free port 80 temporarily (challenge passes through Cloudflare to origin:80)
cd ~/devopsacademy && docker compose stop web

sudo certbot certonly --standalone \
  -d devopsacademy.cloud-stacks.com \
  --email admin@devopsacademy.cloud-stacks.com \
  --agree-tos --no-eff-email

# Restart the web container
cd ~/devopsacademy && docker compose start web
```

The certificates land in `/etc/letsencrypt/live/devopsacademy.cloud-stacks.com/` and are mounted into the web container via docker-compose:

```yaml
volumes:
  - /etc/letsencrypt:/etc/nginx/ssl:ro
```

### Auto-renewal

Certbot's systemd timer (`certbot.timer`) checks twice daily and renews when <30 days remain. Hooks in the renewal config briefly stop/start the web container so the standalone challenge can bind port 80, and a deploy hook reloads nginx afterwards:

- `/etc/letsencrypt/renewal/devopsacademy.cloud-stacks.com.conf` — `pre_hook` / `post_hook`
- `/etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh` — reloads nginx in the container

Test renewal safely:

```bash
sudo certbot renew --dry-run
```

---

## Monitoring Stack

Prometheus scrapes the backend (`/metrics`), node-exporter, nginx-exporter, mongodb-exporter, and cAdvisor. Grafana provides dashboards.

```bash
# Grafana (via the nginx reverse proxy)
https://devopsacademy.cloud-stacks.com/grafana/     # default: admin / devops2026 — CHANGE IT

# From the server only
docker compose exec prometheus wget -qO- localhost:9090/-/healthy
```

Change the Grafana admin password:

```bash
# In ~/devopsacademy/.env on the server
echo "GRAFANA_PASS=your-strong-password" >> .env
docker compose up -d grafana
```

---

## CI/CD Pipeline

### Jenkins (primary)

`Jenkinsfile` — SCM polling every minute, builds images, pushes to Docker Hub, deploys into `/home/ubuntu/devopsacademy`.

> ⚠️ If a Jenkins server polls this repository, every push to `main` triggers a deployment. Disable the Jenkins job or the VM running it if you don't want automatic deploys.

### GitHub Actions (secondary)

`.github/workflows/deploy.yml` — manual dispatch (`workflow_dispatch`) that builds/pushes images and deploys over SSH. Requires these repository secrets: `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN`, `VM_HOST` (the EC2 IP), `VM_SSH_KEY` (private key for user `ubuntu`).

### Manual deployment

See [Application Deployment](#application-deployment) — rsync + `docker compose up -d --build` is all it takes.

---

## Database Management

```bash
# Connect to MongoDB
cd ~/devopsacademy && docker compose exec mongo mongosh

# Common commands
use devopsacademy
show collections
db.enrollments.find()
db.enrollments.countDocuments()

# Backup (to the instance)
docker compose exec mongo mongodump --archive > backup-$(date +%F).archive

# Restore
docker compose exec -T mongo mongorestore --archive < backup-$(date +%F).archive
```

**Instance-level backups** run automatically: the DLM lifecycle policy snapshots the EBS volumes daily and keeps 30 days. Snapshots appear in the EC2 console under *Snapshots* (tagged `devops-academy-snapshot`).

---

## Troubleshooting

### Site returns 521 from Cloudflare
Cloudflare can't reach the origin on 443. Check that nginx is listening on 443 in the container and the port is published:
```bash
docker compose ps web && docker compose logs web --tail 20
sudo ss -tlnp | grep 443
curl -k https://localhost/ -o /dev/null -w "%{http_code}\n"   # should be 200
```

### Changes to nginx.conf not taking effect
The config is baked into the image — rebuild:
```bash
docker compose up -d --build web
```

### Certificate renewal failed
Renewal needs port 80. The pre/post hooks stop/start the web container automatically; if a renewal was interrupted, restart it manually:
```bash
cd ~/devopsacademy && docker compose start web
sudo certbot renew
```

### Backend can't reach MongoDB
```bash
docker compose logs backend --tail 20
docker compose ps mongo
# Nuclear option (deletes data):
docker compose down -v && docker compose up -d
```

### Instance unreachable via SSH
- Security group must allow port 22 from your IP (check `terraform apply` output / AWS console)
- Ensure your SSH key matches the key pair (`devops-academy-key`)

### Disk space
```bash
df -h /
docker system prune -f          # remove unused images/containers
docker volume ls                # do NOT prune named volumes (mongo_data etc.)
```

---

## Maintenance

```bash
# Weekly updates (on the server)
sudo apt update && sudo apt upgrade -y

# Update Docker images
cd ~/devopsacademy && docker compose pull && docker compose up -d

# Check resource usage
docker stats --no-stream
free -h && df -h /

# View logs
docker compose logs --tail=100 backend
docker compose logs --tail=100 web

# Health check
curl -s -o /dev/null -w "site: %{http_code}\n" https://devopsacademy.cloud-stacks.com/
curl -s -o /dev/null -w "api:  %{http_code}\n" https://devopsacademy.cloud-stacks.com/api/courses
cd ~/devopsacademy && docker compose ps
```

### Rebuilding infrastructure

If the instance ever needs replacement:

```bash
cd terraform
terraform destroy    # ⚠️ deletes everything including EBS volumes
terraform init
export TF_VAR_ssh_public_key="$(cat ~/.ssh/id_ed25519.pub)"
terraform apply
# Then: redeploy the app (see Application Deployment) and reissue the certificate (see SSL/TLS)
# Finally: update the Cloudflare A record if the Elastic IP changed
```

---

**Last Updated:** December 2026
**Environment:** AWS us-east-2 · EC2 t3.large · Elastic IP 3.140.157.247
**Maintainer:** DevOps Academy Team
