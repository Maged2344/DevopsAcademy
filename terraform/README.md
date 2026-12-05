# DevOps Academy — Terraform IaC (AWS)

Infrastructure as Code for the DevOps Academy platform on **AWS**. Provisions the full production stack: VPC + security groups, an EC2 instance with Docker pre-installed, Elastic IP, encrypted EBS storage, and automated daily snapshots.

**Current status:** infrastructure **destroyed** (Dec 2026) — redeploy from scratch with the flow in [`DEPLOYMENT.md`](../DEPLOYMENT.md): Terraform → Ansible → DNS. The examples below use the previous production values (`us-east-2`, `t3.large`, EIP `3.140.157.247`) as reference.

---

## 📂 Project Structure

```
terraform/
├── main.tf                    # Provider + module orchestration
├── variables.tf               # Global variable definitions
├── outputs.tf                 # Outputs (IPs, IDs, SSH command)
├── terraform.tfvars           # Deployment configuration (used by default)
├── terraform.tfvars.example   # Configuration template
├── backend.tf.example         # Remote state backend (S3) template
├── deploy.sh                  # Deployment helper script
│
├── modules/
│   ├── compute/               # EC2 (Ubuntu 24.04) + SSH key pair + Elastic IP
│   ├── networking/            # VPC, subnet, IGW, route table, security group
│   ├── storage/               # EBS volume + attachment + DLM snapshot backups
│   └── dns/                   # Route53 records (optional)
│
├── environments/
│   └── aws.tfvars             # Reference configuration values
│
└── scripts/
    └── user_data.sh           # EC2 bootstrap: Docker + Docker Compose install
```

---

## 🚀 Quick Start

### Prerequisites

- Terraform >= 1.0
- AWS CLI configured (`aws configure`) with permissions for EC2, VPC, EBS, IAM
- An SSH key pair on your machine (`~/.ssh/id_ed25519`)

### Deploy

```bash
cd terraform
terraform init

# Inject your SSH public key (creates the EC2 key pair)
export TF_VAR_ssh_public_key="$(cat ~/.ssh/id_ed25519.pub)"

terraform plan     # review (14 resources)
terraform apply    # create
```

`terraform.tfvars` is picked up automatically. To use a specific file:

```bash
terraform apply -var-file=environments/aws.tfvars
```

### What Gets Provisioned (14 resources)

| Resource | Purpose |
|----------|---------|
| VPC + subnet + IGW + route table | Network foundation (10.0.0.0/16) |
| Security group | Inbound 22 / 80 / 443, all outbound |
| EC2 `t3.large` (Ubuntu 24.04) | Docker + Compose bootstrapped via user_data |
| SSH key pair | Created from `TF_VAR_ssh_public_key` |
| Elastic IP | Static public IP |
| EBS volume (100 GB gp3, encrypted) | Data volume at `/dev/sdf` |
| DLM policy + IAM role | Daily snapshots, 30-day retention |

### Outputs

```bash
terraform output public_ip
terraform output ssh_connection_command
terraform output deployment_info
```

---

## 🔧 Key Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `region` | `us-central1` | AWS region |
| `instance_type` | `medium` | `small` → t3.small · `medium` → t3.medium · `large` → t3.large |
| `disk_size_gb` | `50` | Root disk size |
| `storage_size_gb` | `100` | Data EBS volume size |
| `enable_backup` | `true` | Daily DLM snapshots |
| `backup_retention_days` | `30` | Snapshot retention |
| `allowed_ssh_cidr` | `["0.0.0.0/0"]` | Restrict SSH in production |
| `ssh_public_key` | `""` | Passed via `TF_VAR_ssh_public_key` |
| `dns_provider` | `cloudflare` | `none` = DNS managed in Cloudflare (production) |
| `domain_name` | `devopsacademy.cloud-stacks.com` | Application domain |

Full list in [variables.tf](./variables.tf).

---

## 🏗️ Module Details

### `compute`
- Looks up the latest Canonical **Ubuntu 24.04 LTS** AMI (`ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*`)
- Creates the EC2 instance, attaches the SSH key pair, associates an Elastic IP
- Runs `scripts/user_data.sh` on first boot: system packages, Docker Engine, Docker Compose, data directories (`/data/{prometheus,grafana,mongo,app}`), optional data-volume formatting

### `networking`
- VPC with DNS hostnames, public subnet, internet gateway, route table
- Security group with dynamic ingress rules from `allowed_ssh_cidr` / `allowed_http_cidr` / `allowed_https_cidr`

### `storage`
- Encrypted EBS gp3 volume (3000 IOPS, 125 MB/s throughput), attached at `/dev/sdf`
- **DLM lifecycle policy** with an IAM role (created, not looked up) — daily snapshots at 03:00, retention configurable

### `dns`
- Optional Route53 A + CNAME records
- Inactive when `dns_provider = "none"` (production: the `cloud-stacks.com` zone lives on **Cloudflare**; the A record is updated in the Cloudflare dashboard)

---

## 🔄 State Management

State is local (`terraform.tfstate`, gitignored). For team workflows, enable the S3 backend:

```bash
cp backend.tf.example backend.tf
# edit bucket / dynamodb table names
terraform init -migrate-state
```

---

## ⚠️ Important Notes

- `terraform destroy` deletes **everything**, including EBS volumes and snapshots — export data first.
- user_data bootstraps **Docker only**; the application is deployed separately (see [DEPLOYMENT.md](../DEPLOYMENT.md)).
- If the Elastic IP is released and re-created, update the Cloudflare A record.
- Restrict `allowed_ssh_cidr` to your IP for hardened production use.

### ⚠️ Real findings from a plan against the live state (Dec 2026)

1. **`ssh_public_key` must stay in `terraform.tfvars`** — it was passed interactively at deploy time and the local tfvars didn't record it. With the variable empty, `aws_key_pair.main` has `count = 0` and the next plan **destroys the key pair** (the running instance keeps SSH access, but the key pair disappears from AWS and future instances can't use it). Fix applied: the public key is now written in the local (gitignored) `terraform.tfvars`. Verified: plan now reports `0 to add, 1 to change, 0 to destroy`.
2. **Editing `scripts/user_data.sh` changes the instance's `user_data` hash** — the next `apply` updates the instance **in-place** (no replacement), but cloud-init **only executes on first boot**. If you need to re-run the bootstrap, run the commands manually on the server (first-boot log: `/var/log/cloud-init-output.log`).

---

**Last Updated:** December 2026
