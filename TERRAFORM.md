# Terraform Infrastructure as Code — AWS

## 🎯 Overview

A production-ready **Terraform IaC** solution that deploys the DevOps Academy infrastructure on **AWS**:

- ✅ **EC2** (t3) with Docker & Docker Compose pre-installed via user_data
- ✅ **VPC** with subnets, internet gateway, and security groups
- ✅ **EBS gp3** storage + automated DLM snapshots
- ✅ **Elastic IP** for a stable public address
- ✅ **SSH key pair** management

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
├── README.md                  # Detailed documentation
│
├── modules/
│   ├── compute/               # EC2 provisioning (Ubuntu 24.04 + SSH key)
│   ├── networking/            # VPC, subnets, IGW, security groups
│   ├── storage/               # EBS volumes + DLM snapshot backups
│   └── dns/                   # Route53 records (optional)
│
├── environments/
│   └── aws.tfvars             # Reference configuration values
│
└── scripts/
    └── user_data.sh           # EC2 bootstrap: Docker + Compose install
```

---

## 🚀 Quick Start

```bash
cd terraform
terraform init

# Your SSH public key is injected into the EC2 key pair
export TF_VAR_ssh_public_key="$(cat ~/.ssh/id_ed25519.pub)"

terraform plan     # review the 14 resources
terraform apply    # create everything
```

> `terraform.tfvars` is picked up automatically. To use a different file: `terraform apply -var-file=environments/aws.tfvars`

### Deployed environment (production)

| Setting | Value |
|---------|-------|
| Region | `us-east-2` |
| Instance | `t3.large` (2 vCPU / 8 GB) |
| OS | Ubuntu 24.04 LTS (Canonical AMI lookup) |
| Root disk | 50 GB gp3 |
| Data volume | 100 GB gp3, attached at `/dev/sdf` |
| Backups | Daily DLM snapshots, 30-day retention |
| Public IP | Elastic IP |

---

## 📦 Modules

### `modules/networking`
- VPC (`10.0.0.0/16`) with DNS hostnames
- Public subnet + internet gateway + route table
- Security group with dynamic ingress rules (SSH/HTTP/HTTPS from configurable CIDRs)

### `modules/compute`
- Ubuntu 24.04 AMI lookup (Canonical, most recent)
- EC2 instance with user_data bootstrap (Docker + Compose)
- SSH key pair created from `ssh_public_key`
- Elastic IP association

### `modules/storage`
- Encrypted EBS gp3 volume (3000 IOPS, 125 MB/s)
- Volume attachment at `/dev/sdf`
- DLM lifecycle policy + IAM role for daily snapshots

### `modules/dns`
- Optional Route53 records (inactive with `dns_provider = "none"` — DNS is managed in Cloudflare)

---

## 🔧 Configuration Reference

Key variables (see `variables.tf` for all):

| Variable | Default | Description |
|----------|---------|-------------|
| `region` | `us-central1` | AWS region (`us-east-2` in production tfvars) |
| `instance_type` | `medium` | `small` (t3.small), `medium` (t3.medium), `large` (t3.large) |
| `disk_size_gb` | `50` | Root disk size |
| `storage_size_gb` | `100` | Data EBS volume size |
| `enable_backup` | `true` | Daily DLM snapshots |
| `backup_retention_days` | `30` | Snapshot retention |
| `allowed_ssh_cidr` | `["0.0.0.0/0"]` | Restrict SSH in production |
| `ssh_public_key` | `""` | Passed via `TF_VAR_ssh_public_key` |
| `dns_provider` | `cloudflare` | `none` in production (Cloudflare-managed DNS) |
| `domain_name` | `devopsacademy.cloud-stacks.com` | Application domain |

---

## 📤 Outputs

| Output | Description |
|--------|-------------|
| `public_ip` | Elastic IP of the instance |
| `ssh_connection_command` | Ready-to-use SSH command |
| `instance_id` / `instance_name` | EC2 identifiers |
| `vpc_id` / `subnet_id` / `security_group_id` | Network identifiers |
| `storage_volume_id` | EBS data volume |
| `deployment_info` | Summary map |

---

## 🔄 State Management

State is stored locally (`terraform.tfstate`, gitignored). For team workflows, configure the S3 backend from `backend.tf.example`:

```bash
cp backend.tf.example backend.tf
# edit bucket/dynamodb table names
terraform init -migrate-state
```

---

## ⚠️ Notes

- `terraform destroy` **deletes everything** including EBS volumes and their snapshots — export data first if needed.
- The user_data script only bootstraps Docker; the application itself is deployed separately (see [DEPLOYMENT.md](../DEPLOYMENT.md)).
- If the Elastic IP is released/re-created, update the Cloudflare A record.

---

**Last Updated:** December 2026
