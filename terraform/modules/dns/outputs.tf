################################################################################
# DNS Module - Outputs
################################################################################

output "dns_records" {
  description = "DNS records created"
  value = {
    domain_name  = var.domain_name
    public_ip    = var.public_ip
    dns_provider = var.dns_provider
    a_record = (
      var.dns_provider == "route53" && length(aws_route53_record.main) > 0 ? aws_route53_record.main[0].name : "Not configured"
    )
  }
}
