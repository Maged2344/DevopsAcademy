################################################################################
# Compute Module - Outputs
################################################################################

output "instance_id" {
  description = "Instance ID"
  value       = aws_instance.main.id
}

output "instance_name" {
  description = "Instance name"
  value       = aws_instance.main.tags["Name"]
}

output "public_ip" {
  description = "Public IP address"
  value       = var.enable_public_ip ? aws_eip.main[0].public_ip : aws_instance.main.public_ip
}

output "private_ip" {
  description = "Private IP address"
  value       = aws_instance.main.private_ip
}

output "instance_username" {
  description = "Default SSH username"
  value       = "ubuntu"
}
