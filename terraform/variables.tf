################################################################################
# Global Variables — DevOps Academy Terraform (AWS)
#
# Real values live in terraform.tfvars (gitignored). This file defines what
# exists, defaults, and validation. Full docs: terraform/README.md
#
# NOTE: some variables below are LEGACY from the original multi-cloud design
# (gcp/azure/alibaba/oracle rows and image variables). They are harmless —
# the root module is AWS-only — but kept so nothing breaks if you re-add
# providers later.
################################################################################

# --- GENERAL ------------------------------------------------------------------

variable "cloud_provider" {
  description = "Cloud provider to deploy on (aws, gcp, azure, alibaba, oracle)"
  type        = string
  validation {
    # Legacy validation — the root module only implements aws
    condition     = contains(["aws", "gcp", "azure", "alibaba", "oracle"], lower(var.cloud_provider))
    error_message = "cloud_provider must be one of: aws, gcp, azure, alibaba, oracle"
  }
}

variable "project_name" {
  description = "Project name (used to name VPC, SG, key pair, volumes…)"
  type        = string
  default     = "devops-academy"
}

variable "environment" {
  description = "Environment (dev, staging, prod)"
  type        = string
  default     = "prod"
}

variable "region" {
  description = "AWS region to deploy into"
  type        = string
  default     = "us-central1" # legacy default — production uses us-east-2
}

variable "instance_type" {
  description = "Instance size (small/medium/large) — mapped to t3.* per provider"
  type        = string
  default     = "medium" # production uses "large" → t3.large
}

# --- COMPUTE INSTANCE -----------------------------------------------------------

variable "instance_name" {
  description = "Name of the EC2 instance (Name tag)"
  type        = string
  default     = "devops-academy-server"
}

variable "os_image" {
  description = "OS image key — resolved via AMI data lookup (Ubuntu 24.04 Noble)"
  type        = string
  default     = "ubuntu-2404-lts"
}

variable "disk_size_gb" {
  description = "Root EBS volume size in GB (gp3)"
  type        = number
  default     = 50
}

variable "enable_public_ip" {
  description = "Enable a public IP — also controls the Elastic IP in the compute module"
  type        = bool
  default     = true
}

variable "ssh_public_key" {
  description = "SSH PUBLIC key for EC2 access (creates the EC2 key pair when set)"
  type        = string
  default     = ""
}

# --- NETWORKING -----------------------------------------------------------------

variable "vpc_cidr" {
  description = "VPC CIDR block"
  type        = string
  default     = "10.0.0.0/16"
}

variable "subnet_cidr" {
  description = "Public subnet CIDR block (must be inside the VPC CIDR)"
  type        = string
  default     = "10.0.1.0/24"
}

variable "allowed_ssh_cidr" {
  description = "CIDR blocks allowed to reach port 22 (SSH)"
  type        = list(string)
  default     = ["0.0.0.0/0"] # Restrict this in production
}

variable "allowed_http_cidr" {
  description = "CIDR blocks allowed to reach port 80 (HTTP)"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "allowed_https_cidr" {
  description = "CIDR blocks allowed to reach port 443 (HTTPS)"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

# --- ORACLE CLOUD (LEGACY — unused in the AWS-only setup) -----------------------

variable "tenancy_ocid" {
  description = "Oracle Cloud Tenancy OCID"
  type        = string
  default     = ""
}

# --- DNS ------------------------------------------------------------------------

variable "domain_name" {
  description = "Domain name for the application"
  type        = string
  default     = "devopsacademy.cloud-stacks.com"
}

variable "dns_provider" {
  description = "DNS provider (route53 | none). Legacy options (cloudflare, gcloud…) are no longer implemented — the production deployment uses \"none\" because the cloud-stacks.com zone lives on Cloudflare"
  type        = string
  default     = "cloudflare" # legacy default — production tfvars uses "none"
}

variable "cloudflare_zone_id" {
  description = "Cloudflare Zone ID (unused with dns_provider = none)"
  type        = string
  default     = ""
  sensitive   = true
}

variable "cloudflare_api_token" {
  description = "Cloudflare API Token (unused with dns_provider = none)"
  type        = string
  default     = ""
  sensitive   = true
}

# --- SSL/TLS --------------------------------------------------------------------

variable "enable_ssl" {
  description = "Enable SSL/TLS with Let's Encrypt (informational — certs are issued on the server by certbot)"
  type        = bool
  default     = true
}

variable "letsencrypt_email" {
  description = "Email for Let's Encrypt certificate registration"
  type        = string
  default     = "admin@devopsacademy.cloud-stacks.com"
}

# --- CONTAINER IMAGES (LEGACY — informational; images are pulled by docker-compose) ---

variable "docker_registry" {
  description = "Docker registry URL (passed into the user_data script)"
  type        = string
  default     = "docker.io"
}

variable "backend_image" {
  description = "Backend Docker image"
  type        = string
  default     = "node:20-alpine"
}

variable "mongo_image" {
  description = "MongoDB Docker image"
  type        = string
  default     = "mongo:7"
}

variable "nginx_image" {
  description = "Nginx Docker image"
  type        = string
  default     = "nginx:alpine"
}

variable "prometheus_image" {
  description = "Prometheus Docker image"
  type        = string
  default     = "prom/prometheus:latest"
}

variable "grafana_image" {
  description = "Grafana Docker image"
  type        = string
  default     = "grafana/grafana:latest"
}

# --- STORAGE & BACKUPS ------------------------------------------------------------

variable "storage_size_gb" {
  description = "Extra EBS data volume size in GB (gp3, encrypted, /dev/sdf)"
  type        = number
  default     = 100
}

variable "enable_backup" {
  description = "Enable automated daily EBS snapshots (DLM lifecycle policy)"
  type        = bool
  default     = true
}

variable "backup_retention_days" {
  description = "Number of daily snapshots DLM keeps before deleting old ones"
  type        = number
  default     = 30
}

# --- TAGS/LABELS ------------------------------------------------------------------

variable "tags" {
  description = "Common tags applied to ALL AWS resources (via provider default_tags)"
  type        = map(string)
  default = {
    project     = "devops-academy"
    managed_by  = "terraform"
    environment = "production"
  }
}

variable "labels" {
  description = "Common labels merged into resource labels"
  type        = map(string)
  default = {
    project    = "devops-academy"
    managed_by = "terraform"
  }
}
