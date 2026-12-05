# DevOps Academy — Complete Deployment Guide (AWS)

The end-to-end guide to deploy **everything yourself from scratch**: Terraform provisions the infrastructure, Ansible configures the server and deploys the app, then DNS + SSL make it live.

> **Flow:** Terraform (infra) → Ansible (server + app) → DNS (Cloudflare) → Verify → CI/CD (optional)

---

## Table of Contents

1. [Prerequisites](#1-prerequisites)
2. [Step 1 — Terraform: provision the infrastructure](#2-step-1--terraform-provision-the-infrastructure)
3. [Step 2 — Ansible: configure the server + deploy the app](#3-step-2--ansible-configure-the-server--deploy-the-app)
4. [Step 3 — DNS: point the domain at the new server](#4-step-3--dns-point-the-domain-at-the-new-server)
5. [Step 4 — SSL: the certificate](#5-step-4--ssl-the-certificate)
6. [Step 5 — Verify everything](#6-step-5--verify-everything)
7. [CI/CD options (optional)](#7-cicd-options-optional)
8. [Where every secret is stored](#8-where-every-secret-is-stored)
9. [Teardown](#9-teardown)

---

## 1. Prerequisites

On **your machine**:

| Tool | Check | Used for |
|------|-------|----------|
| AWS CLI v2 | `aws --version` | Terraform's API calls |
| Terraform ≥ 1.0 | `terraform version` | Infrastructure |
| Ansible ≥ 2.15 | `ansible --version` | Server configuration |
| Docker | `docker --version` | (optional) local validation |
| SSH key pair | `ls ~/.ssh/id_ed25519*` | Instance access |

**Credentials & keys to have ready:**

| Item | Where | What it's for |
|------|-------|---------------|
| AWS access keys | `aws configure` → `~/.aws/credentials` | Terraform + AWS CLI |
| SSH private key | `~/.ssh/id_ed25519` (local) | SSH + Ansible |
| SSH **public** key | `~/.ssh/id_ed25519.pub` | Injected into `terraform.tfvars` → creates the EC2 key pair |
| Docker Hub token | Docker Hub → Account Settings → Security | CI/CD image pushes |
| AI API key | Your AI provider (any OpenAI-compatible endpoint) | Chatbot (`/api/chatbot`) — optional |
| Cloudflare account | dash.cloudflare.com | DNS A record |

> **⚠️ Nothing secret is committed to git.** See [§8 Where every secret is stored](#8-where-every-secret-is-stored) for the full map.

---

## 2. Step 1 — Terraform: provision the infrastructure

Full details: [`terraform/README.md`](terraform/README.md)

```bash
cd terraform

# 1. Configure your values (copy the example)
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars` — the values that matter:

```hcl
region         = "us-east-2"
instance_type  = "large"              # t3.large (8GB RAM — runs the whole stack)
ssh_public_key = "<paste your ~/.ssh/id_ed25519.pub content here>"   # creates the EC2 key pair
dns_provider   = "none"               # DNS lives in Cloudflare (see Step 3)
```

> ⚠️ **`ssh_public_key` must stay set.** With it empty, `aws_key_pair` has `count = 0` and the next plan **destroys the key pair**.

```bash
# 2. Initialize (downloads the AWS provider) + validate
terraform init
terraform validate

# 3. Preview + create (14 resources: VPC, subnet, IGW, route table, SG,
#    EC2 t3.large with Docker pre-installed, Elastic IP, EBS volume,
#    DLM daily snapshot backups)
terraform plan
terraform apply          # type: yes

# 4. Note the outputs — you'll need them in the next steps
terraform output public_ip            # e.g. 3.14.157.247  ← your NEW Elastic IP
terraform output ssh_connection_command
```

**What Terraform created:**

| Resource | Details |
|----------|---------|
| VPC + subnet + IGW + route table | `10.0.0.0/16`, public subnet `10.0.1.0/24` |
| Security group | Only ports **22, 80, 443** open |
| EC2 `t3.large` | Ubuntu 24.04, Docker + Compose pre-installed via cloud-init (`terraform/scripts/user_data.sh`) |
| Elastic IP | Static public IP (stable across stop/start) |
| EBS volume 100 GB gp3 | Encrypted, attached as `/dev/sdf`, mounted at `/mnt/data` |
| DLM backup policy | Daily snapshots at 03:00 UTC, keeps 30 |

> **Smoke-test before continuing:** `ssh -i ~/.ssh/id_ed25519 ubuntu@<EIP> "docker --version"` — should print a Docker version. If not, wait a minute (cloud-init runs on first boot) and check `/var/log/cloud-init-output.log` on the instance.

---

## 3. Step 2 — Ansible: configure the server + deploy the app

Full details: [`ansible/README.md`](ansible/README.md)

Ansible runs **6 roles in order** (`playbooks/site.yml`):
`common` (packages, swap, UFW, fail2ban, sysctl) → `docker` (engine + daemon config + prune cron) → `app` (clone repo, `.env`, compose up, health check, backups) → `ssl` (certbot + renewal) → `monitoring` (Prometheus/Grafana config) → `jenkins` (CI/CD server on this VM, served at `/jenkins/`).

```bash
# 1. Install Ansible + collections
pip install ansible
cd ansible
ansible-galaxy install -r requirements.yml

# 2. Point Ansible at your NEW server — no file edits needed:
export SERVER_IP=<your-new-EIP>       # overrides inventory default
export SSH_KEY_PATH=~/.ssh/id_ed25519 # overrides inventory default

# 3. Test connectivity
ansible all -m ping

# 4. Run the full setup
ansible-playbook playbooks/site.yml
```

That single playbook does the whole server + app deploy:
- clones this repo to `/home/ubuntu/devopsacademy`
- generates `.env` (mode 0600)
- brings up the 10-container Docker Compose stack
- issues the Let's Encrypt certificate + renewal hooks
- renders the Prometheus/Grafana configs
- waits for HTTP health on port 80 and prints container status

**Secrets — Ansible Vault (already configured):**

All runtime secrets (JWT signing secret, Grafana password, SMTP creds, AI key) live in an **encrypted** `ansible/inventory/group_vars/all/vault.yml` (AES256). `main.yml` in the same directory maps the plain names (`jwt_secret`, `grafana_admin_password`, …) to the encrypted `vault_*` values — no secret is in plaintext anywhere in git anymore.

The vault password file is `~/.vault-pass-ansible` (mode 0600, **outside** the repo, referenced by `ansible.cfg` → `vault_password_file`). On a NEW machine, either copy that file over, or delete the `vault_password_file` line in `ansible.cfg` to be prompted for the password instead:

```bash
ansible-vault edit inventory/group_vars/all/vault.yml    # change a secret
ansible-vault rekey inventory/group_vars/all/vault.yml   # change the vault password
```

```bash
# Per-run overrides still work (--extra-vars beats the vault mapping):
ansible-playbook playbooks/site.yml -e "vault_grafana_password=<strong-password>"

# The chatbot: AI_ENDPOINT/AI_KEY/AI_MODEL are wired through the vault —
# empty key → canned replies. For real AI answers:
#   1. ansible-vault edit ... → set vault_ai_key to a real OpenAI-compatible key
#   2. set ai_endpoint/ai_model (in main.yml, or per-run below)
ansible-playbook playbooks/site.yml -e "ai_endpoint=https://api.openai.com/v1 ai_model=gpt-4.1"
```

> **The server `.env`:** generated by the `app` role from `roles/app/templates/env.j2` (mode 0600) and **overwritten on every deploy** — never hand-edit it on the server; edit the vault and re-run the playbook.

### Selective runs / day-2 operations

```bash
ansible-playbook playbooks/setup.yml                     # server prep only (packages + Docker)
ansible-playbook playbooks/deploy.yml                    # app update only (git pull + rebuild)
ansible-playbook playbooks/ssl.yml                       # certificates only (e.g. after DNS update)
ansible-playbook playbooks/monitoring.yml                # monitoring config only
ansible-playbook playbooks/jenkins.yml                   # Jenkins only
ansible-playbook playbooks/rollback.yml -e "commit=abc"  # revert to a commit
ansible-playbook playbooks/site.yml --tags "docker,app"  # subset of roles
```

### ⚠️ Known overlaps (fix if adopting Ansible fully)

1. **SSL:** the `ssl` role adds its own renewal cron + hook; the compose stack mounts `/etc/letsencrypt` directly while the role copies certs to `~/devopsacademy/ssl/`. Align one mechanism (details in `ansible/README.md`).
2. **UFW:** enabling host firewall is defense-in-depth on top of the AWS SG — make sure port 22 stays allowed **before** `ufw enable` or you lock yourself out.
3. **WSL quirk:** if Ansible warns *"world writable directory … ignoring ansible.cfg"*, run `ANSIBLE_CONFIG=$PWD/ansible.cfg ansible-playbook ...`.

---

## 4. Step 3 — DNS: point the domain at the new server

The `cloud-stacks.com` zone lives in **Cloudflare** — Terraform does not manage DNS (`dns_provider = "none"`).

1. Log in to [dash.cloudflare.com](https://dash.cloudflare.com) → zone `cloud-stacks.com` → **DNS**
2. Update the **A record**: `devopsacademy` → **your new Elastic IP** (from `terraform output public_ip`) — **Proxied** (orange cloud) enabled
3. Delete the temporary Windows hosts entry if you ever added one (`C:\Windows\System32\drivers\etc\hosts` — the `104.21.x.x devopsacademy…` line) and `ipconfig /flushdns`

> Every redeploy creates a **new** Elastic IP → repeat this step. (Optional: use `dns_provider = "route53"` + a Route53 zone if you'd rather Terraform manage DNS records.)

---

## 5. Step 4 — SSL: the certificate

Two options — the flow above (Ansible `ssl` role) does **option A** automatically:

**A. Let Ansible/certbot do it (default):** the `ssl` role stops the web container, issues the cert standalone, restarts it, and installs a renewal post-hook. Verify with:
```bash
ssh -i ~/.ssh/id_ed25519 ubuntu@$SERVER_IP "sudo certbot renew --dry-run"
```

**B. Manual (as previously done):**
```bash
ssh -i ~/.ssh/id_ed25519 ubuntu@$SERVER_IP
sudo docker stop devopsacademy-web
sudo certbot certonly --standalone --non-interactive --agree-tos \
  --email admin@devopsacademy.cloud-stacks.com -d devopsacademy.cloud-stacks.com
sudo docker start devopsacademy-web
```

nginx expects the certs at `/etc/nginx/ssl/live/<domain>/` — provided by the compose mount `/etc/letsencrypt:/etc/nginx/ssl:ro`. Details: [`nginx/README.md`](nginx/README.md).

**Cloudflare mode:** keep the zone **Proxied** + SSL/TLS mode **Full (strict)** — Cloudflare verifies the origin cert end-to-end.

---

## 6. Step 5 — Verify everything

```bash
# From your machine
curl -s -o /dev/null -w "%{http_code}\n" https://devopsacademy.cloud-stacks.com     # expect 200
curl -sI https://devopsacademy.cloud-stacks.com | grep -i strict-transport          # security header

# On the server — all 10 containers up
ssh -i ~/.ssh/id_ed25519 ubuntu@$SERVER_IP "docker ps --format 'table {{.Names}}\t{{.Status}}'"

# Monitoring targets green (expect up; manar-app-backend is a leftover)
ssh -i ~/.ssh/id_ed25519 ubuntu@$SERVER_IP \
  "curl -s http://localhost:9090/api/v1/targets | grep -o '\"job\":\"[^\"]*\",\"health\":\"[^\"]*\"'"

# Grafana dashboard (admin / devops2026 by default)
https://devopsacademy.cloud-stacks.com/grafana/
```

---

## 7. CI/CD options (optional)

| Path | Trigger | Setup | Doc |
|------|---------|-------|-----|
| **Jenkins (same VM)** | Auto on every push | Installed by the Ansible `jenkins` role — UI at **`https://<domain>/jenkins/`**. First login: `sudo cat /var/lib/jenkins/secrets/initialAdminPassword` on the server. Create a pipeline job pointing at this repo's `Jenkinsfile` (credential: `dockerhub-credentials`). | [`Jenkinsfile`](Jenkinsfile) · [`ansible/README.md`](ansible/README.md) |
| **GitHub Actions** | Manual button | Repo → Settings → Secrets → Actions: `DOCKERHUB_USERNAME`, `DOCKERHUB_TOKEN`, `VM_HOST` (the EIP), `VM_SSH_KEY` (private key content) | [`.github/workflows/deploy.yml`](.github/workflows/deploy.yml) |
| **Ansible** | Manual, on demand | `ansible-playbook playbooks/deploy.yml` with `SERVER_IP` env | [`ansible/README.md`](ansible/README.md) |

### Jenkins first setup (after the Ansible deploy)

1. Open `https://<domain>/jenkins/` → paste the initial admin password:
   ```bash
   ssh -i ~/.ssh/id_ed25519 ubuntu@$SERVER_IP "cat /var/lib/jenkins/secrets/initialAdminPassword"
   ```
2. Install suggested plugins → create the admin user
3. Add the Docker Hub credential: Manage Jenkins → Credentials → Add → **ID: `dockerhub-credentials`** (username + token)
4. Create a **Pipeline** job → Pipeline script from SCM → this repo → it uses the [`Jenkinsfile`](Jenkinsfile)
5. Every push to `main` auto-deploys (pollSCM every minute)

---

## 8. Where every secret is stored

**Nothing secret is committed to git** — all files below are gitignored (or live outside the repo entirely).

| Secret | Stored where | Used by | Notes |
|--------|--------------|---------|-------|
| AWS access keys | `~/.aws/credentials` (local) or env vars | Terraform, AWS CLI | Create via IAM console; rotate regularly |
| SSH private key | `~/.ssh/id_ed25519` (local) | SSH, Ansible | Never leaves your machine |
| SSH public key | `terraform/terraform.tfvars` (gitignored) | Terraform → EC2 key pair | ⚠️ keep it set or the key pair gets destroyed |
| Docker Hub username/token | **Jenkins**: credential `dockerhub-credentials` · **GitHub**: secrets `DOCKERHUB_USERNAME`/`DOCKERHUB_TOKEN` | CI/CD pushes | Create token in Docker Hub → Security |
| AI API key (chatbot) | **Ansible Vault**: `vault_ai_key` (encrypted, committed) — imported from the local `.env` | `backend` container via `AI_KEY`/`AI_ENDPOINT` | Optional — without it the chatbot uses canned replies |
| Grafana admin | **Ansible Vault**: `vault_grafana_password` (current live value) | Grafana container (via server `.env`) | Rotate: `docker exec devopsacademy-grafana grafana-cli admin reset-admin-password <new>`, then update the vault |
| JWT signing secret | **Ansible Vault**: `vault_jwt_secret` (fresh random value — the old hardcoded one was committed to git) | backend auth | `docker-compose.yml` reads `${JWT_SECRET}` from the server `.env` |
| SMTP credentials | **Ansible Vault**: `vault_smtp_user`/`vault_smtp_pass` | backend email | Empty = notifications disabled |
| Ansible secrets | `ansible/inventory/group_vars/all/vault.yml` — AES256-encrypted; password file `~/.vault-pass-ansible` (outside the repo) | ansible roles/templates | `ansible-vault edit` to change; `ansible-vault rekey` to change the password |
| Cloudflare account/DNS | Cloudflare dashboard (no API token in repo) | DNS A record, proxied TLS | |
| Let's Encrypt certs | On the server: `/etc/letsencrypt/live/<domain>/` | nginx, certbot renewal | Not a secret to store — issued by certbot |
| Jenkins admin password | First-run password on the server: `/var/lib/jenkins/secrets/initialAdminPassword` (readable by `ubuntu`); then your own admin user | Jenkins UI at `https://<domain>/jenkins/` | Set up on first login |
| MongoDB backup | `~/CloudStacks/devopsacademy-mongo-backup-20261205.tar.gz` (local) | restore: `mongorestore` | Taken before the Dec 2025 teardown |

**Restore the DB after a fresh deploy (optional):**
```bash
scp -i ~/.ssh/id_ed25519 ~/CloudStacks/devopsacademy-mongo-backup-20261205.tar.gz ubuntu@<EIP>:/tmp/
ssh -i ~/.ssh/id_ed25519 ubuntu@<EIP> \
  "cd /tmp && tar -xzf mongo-backup-final.tar.gz && \
   docker cp mongo-backup-final devopsacademy-mongo:/tmp/ && \
   docker exec devopsacademy-mongo mongorestore --drop /tmp/mongo-backup-final"
```

---

## 9. Teardown

Everything Terraform created is destroyed by one command:

```bash
cd terraform
terraform destroy     # type: yes  → destroys all 14 resources
```

**What survives a destroy** (clean these up manually if desired):
- **Cloudflare DNS A record** — update or delete it (it points at the released IP)
- **The local state/backup files** — `terraform.tfstate*`, the Mongo backup tarball
- **Jenkins** — installed natively on the EC2 VM by the Ansible `jenkins` role, so `terraform destroy` removes it along with the instance (Jenkins state lives in `/var/lib/jenkins` on the VM — no backups unless you copy it)
- **Docker Hub images** — `magedmohamed/devopsacademy-web` / `-backend` (harmless leftovers)

---

## Quick reference — the whole flow in one block

```bash
# ── 1. TERRAFORM: infrastructure ──────────────────────────────
cd terraform
terraform init && terraform plan && terraform apply
export EIP=$(terraform output -raw public_ip)

# ── 2. ANSIBLE: server config + app deploy ────────────────────
cd ../ansible
export SERVER_IP=$EIP SSH_KEY_PATH=~/.ssh/id_ed25519
ansible all -m ping
ansible-playbook playbooks/site.yml

# ── 3. DNS: Cloudflare A record → $EIP (proxied) — manual step ─

# ── 4. VERIFY ──────────────────────────────────────────────────
curl -s -o /dev/null -w "%{http_code}\n" https://devopsacademy.cloud-stacks.com   # 200
```

---

**Last updated:** December 2026 — rewritten for the terraform → ansible self-deployment flow.
