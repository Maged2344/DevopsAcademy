################################################################################
# Terraform Root Module — DevOps Academy (AWS)
#
# WHAT THIS DOES:
#   Provisions the entire production infrastructure on AWS:
#     1. networking module → VPC, subnet, internet gateway, route table,
#        security group (SSH/HTTP/HTTPS ingress, all egress)
#     2. compute module    → EC2 (Ubuntu 24.04, t3.large) + SSH key pair +
#        Elastic IP + Docker pre-installed via user_data script
#     3. storage module    → encrypted EBS volume (100GB gp3) attached to the
#        instance + daily DLM snapshot backups
#     4. dns module        → Route53 records (inactive: dns_provider = "none",
#        the cloud-stacks.com zone lives on Cloudflare)
#
# STATE:
#   Local state (terraform.tfstate, gitignored). See backend.tf.example for
#   remote-state options. Full docs: terraform/README.md
################################################################################

terraform {
  required_version = ">= 1.0" # Terraform CLI version floor

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0" # AWS provider v5.x (v5.100.0 in the lockfile)
    }
  }
}

################################################################################
# AWS PROVIDER — region comes from variables (us-east-2 in production),
# and every created resource automatically gets the tags from var.tags
################################################################################

provider "aws" {
  region = var.region

  default_tags {
    tags = var.tags # applied to ALL resources: project/environment/managed_by
  }
}

################################################################################
# LOCALS — values computed once and reused
################################################################################

locals {
  cloud_provider_lower = lower(var.cloud_provider)

  # Labels merged into every resource: user labels + provider + environment
  common_labels = merge(
    var.labels,
    {
      cloud_provider = local.cloud_provider_lower
      environment    = var.environment
    }
  )
}

################################################################################
# MODULE 1 — NETWORKING (runs first; everything else references its outputs)
################################################################################

module "networking" {
  source = "./modules/networking"

  cloud_provider     = local.cloud_provider_lower
  project_name       = var.project_name
  environment        = var.environment
  region             = var.region
  vpc_cidr           = var.vpc_cidr         # 10.0.0.0/16
  subnet_cidr        = var.subnet_cidr      # 10.0.1.0/24
  allowed_ssh_cidr   = var.allowed_ssh_cidr # SG ingress rules
  allowed_http_cidr  = var.allowed_http_cidr
  allowed_https_cidr = var.allowed_https_cidr
  labels             = local.common_labels
  tags               = var.tags
}

################################################################################
# MODULE 2 — COMPUTE (depends on networking outputs: vpc/subnet/SG)
#
# user_data: the cloud-init script (scripts/user_data.sh) rendered with the
# docker_registry variable and base64-encoded — AWS runs it on first boot to
# install Docker + Compose and prepare data directories.
################################################################################

module "compute" {
  source = "./modules/compute"

  cloud_provider    = local.cloud_provider_lower
  project_name      = var.project_name
  environment       = var.environment
  region            = var.region
  instance_name     = var.instance_name
  instance_type     = var.instance_type    # "large" → t3.large (via map)
  os_image          = var.os_image         # ubuntu-2404-lts (AMI lookup)
  disk_size_gb      = var.disk_size_gb     # root volume size
  enable_public_ip  = var.enable_public_ip # also controls the Elastic IP
  vpc_id            = module.networking.vpc_id
  subnet_id         = module.networking.subnet_id
  security_group_id = module.networking.security_group_id
  ssh_public_key    = var.ssh_public_key # injects your ~/.ssh/*.pub
  labels            = local.common_labels
  tags              = var.tags
  user_data = base64encode(templatefile("${path.module}/scripts/user_data.sh", {
    docker_registry = var.docker_registry
  }))
}

################################################################################
# MODULE 3 — STORAGE (depends on the instance ID; EBS + DLM backups)
################################################################################

module "storage" {
  source = "./modules/storage"

  cloud_provider   = local.cloud_provider_lower
  project_name     = var.project_name
  environment      = var.environment
  region           = var.region
  instance_id      = module.compute.instance_id
  storage_size_gb  = var.storage_size_gb       # 100 GB gp3 encrypted
  enable_backup    = var.enable_backup         # DLM policy toggle
  backup_retention = var.backup_retention_days # keep 30 snapshots
  labels           = local.common_labels
  tags             = var.tags
}

################################################################################
# MODULE 4 — DNS (Route53; inactive with dns_provider = "none" because the
# cloud-stacks.com zone lives on Cloudflare and the A record is managed there)
################################################################################

module "dns" {
  source = "./modules/dns"

  cloud_provider = local.cloud_provider_lower
  domain_name    = var.domain_name
  dns_provider   = var.dns_provider
  public_ip      = module.compute.public_ip # A record target
  labels         = local.common_labels
  tags           = var.tags
}
