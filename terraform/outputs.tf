################################################################################
# Terraform Outputs — DevOps Academy (AWS)
#
# Everything here is printed after `terraform apply` and always available via:
#   terraform output                  (formatted)
#   terraform output -json            (machine-readable)
#   terraform output -raw public_ip   (single value)
################################################################################

# --- COMPUTE OUTPUTS ------------------------------------------------------------

output "instance_id" {
  description = "ID of the EC2 instance"
  value       = module.compute.instance_id
}

output "instance_name" {
  description = "Name of the EC2 instance"
  value       = module.compute.instance_name
}

output "public_ip" {
  description = "Elastic IP of the instance (3.140.157.247 in production) — the DNS A record target"
  value       = module.compute.public_ip
}

output "private_ip" {
  description = "Private IP of the instance inside the VPC"
  value       = module.compute.private_ip
}

output "instance_username" {
  description = "Default SSH username (ubuntu on the AMI)"
  value       = module.compute.instance_username
}

# --- NETWORKING OUTPUTS ----------------------------------------------------------

output "vpc_id" {
  description = "VPC ID"
  value       = module.networking.vpc_id
}

output "subnet_id" {
  description = "Public subnet ID"
  value       = module.networking.subnet_id
}

output "security_group_id" {
  description = "Security group ID (SSH/HTTP/HTTPS ingress)"
  value       = module.networking.security_group_id
}

# --- DNS OUTPUTS ------------------------------------------------------------------

output "domain_name" {
  description = "Domain name configured"
  value       = var.domain_name
}

# output "dns_records" {
#   # ⛔ commented out with the dns module in main.tf — DNS is managed by
#   # Cloudflare, so Terraform has no Route53 records to report.
#   description = "DNS records created (Cloudflare manages DNS — module disabled)"
#   value       = module.dns.dns_records
# }

# --- STORAGE OUTPUTS ----------------------------------------------------------------

output "storage_volume_id" {
  description = "ID of the extra EBS data volume"
  value       = module.storage.volume_id
}

output "storage_mount_point" {
  description = "Mount point of the data volume on the instance (/mnt/data)"
  value       = module.storage.mount_point
}

# --- CONVENIENCE OUTPUTS ------------------------------------------------------------

output "ssh_connection_command" {
  description = "Ready-to-use SSH command (insert your key path)"
  value       = "ssh ${module.compute.instance_username}@${module.compute.public_ip}"
}

output "deployment_info" {
  description = "Deployment summary (one glance)"
  value = {
    cloud_provider = lower(var.cloud_provider)
    region         = var.region
    instance_ip    = module.compute.public_ip
    domain_name    = var.domain_name
    public_ip      = module.compute.public_ip
    status         = "Deployed successfully"
  }
}
