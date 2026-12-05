################################################################################
# Storage Module - Outputs
################################################################################

output "volume_id" {
  description = "Storage volume ID"
  value       = aws_ebs_volume.main.id
}

output "mount_point" {
  description = "Mount point for storage"
  value       = "/dev/sdf"
}

output "volume_size_gb" {
  description = "Volume size in GB"
  value       = var.storage_size_gb
}
