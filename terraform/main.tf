################################################################################
# Provider Configuration
#
# AWS-only deployment for DevOps Academy.
# (Other cloud providers removed — they required credentials that are not
# configured and blocked terraform plan even with zero resources.)
################################################################################

terraform {
  required_version = ">= 1.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

################################################################################

provider "aws" {
  region = var.region

  default_tags {
    tags = var.tags
  }
}

################################################################################

locals {
  cloud_provider_lower = lower(var.cloud_provider)

  common_labels = merge(
    var.labels,
    {
      cloud_provider = local.cloud_provider_lower
      environment    = var.environment
    }
  )
}

################################################################################

module "networking" {
  source = "./modules/networking"

  cloud_provider     = local.cloud_provider_lower
  project_name       = var.project_name
  environment        = var.environment
  region             = var.region
  vpc_cidr           = var.vpc_cidr
  subnet_cidr        = var.subnet_cidr
  allowed_ssh_cidr   = var.allowed_ssh_cidr
  allowed_http_cidr  = var.allowed_http_cidr
  allowed_https_cidr = var.allowed_https_cidr
  labels             = local.common_labels
  tags               = var.tags
}

################################################################################

module "compute" {
  source = "./modules/compute"

  cloud_provider    = local.cloud_provider_lower
  project_name      = var.project_name
  environment       = var.environment
  region            = var.region
  instance_name     = var.instance_name
  instance_type     = var.instance_type
  os_image          = var.os_image
  disk_size_gb      = var.disk_size_gb
  enable_public_ip  = var.enable_public_ip
  vpc_id            = module.networking.vpc_id
  subnet_id         = module.networking.subnet_id
  security_group_id = module.networking.security_group_id
  ssh_public_key    = var.ssh_public_key
  labels            = local.common_labels
  tags              = var.tags
  user_data = base64encode(templatefile("${path.module}/scripts/user_data.sh", {
    docker_registry = var.docker_registry
  }))
}

################################################################################

module "storage" {
  source = "./modules/storage"

  cloud_provider      = local.cloud_provider_lower
  project_name        = var.project_name
  environment         = var.environment
  region              = var.region
  instance_id         = module.compute.instance_id
  storage_size_gb     = var.storage_size_gb
  enable_backup       = var.enable_backup
  backup_retention    = var.backup_retention_days
  labels              = local.common_labels
  tags                = var.tags
}

################################################################################

module "dns" {
  source = "./modules/dns"

  cloud_provider = local.cloud_provider_lower
  domain_name    = var.domain_name
  dns_provider   = var.dns_provider
  public_ip      = module.compute.public_ip
  labels         = local.common_labels
  tags           = var.tags
}
