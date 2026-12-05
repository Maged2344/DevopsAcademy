terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

################################################################################
# DNS MODULE — AWS Route53
#
# WHAT IT CREATES (when active):
#   1. data.aws_route53_zone.main — finds the hosted zone for the domain
#   2. aws_route53_record.main    — A record: domain → instance public IP
#   3. aws_route53_record.www     — CNAME: www.<domain> → <domain>
#
# ⚠️ INACTIVE IN PRODUCTION (dns_provider = "none"): the cloud-stacks.com
# zone lives on Cloudflare, so the A record (→ 3.140.157.247, proxied) is
# managed in the Cloudflare dashboard. Every resource here is guarded by
# count = (dns_provider == "route53"), so nothing is created otherwise.
################################################################################

# 1. HOSTED ZONE LOOKUP — only when dns_provider == "route53"
data "aws_route53_zone" "main" {
  count = var.dns_provider == "route53" ? 1 : 0
  name  = "${var.domain_name}."
}

# 2. A RECORD — points the domain at the EC2 Elastic IP (TTL 5 min)
resource "aws_route53_record" "main" {
  count   = var.dns_provider == "route53" ? 1 : 0
  zone_id = data.aws_route53_zone.main[0].zone_id
  name    = var.domain_name
  type    = "A"
  ttl     = 300
  records = [var.public_ip]
}

# 3. WWW CNAME — www.<domain> redirects DNS to the bare domain
resource "aws_route53_record" "www" {
  count   = var.dns_provider == "route53" ? 1 : 0
  zone_id = data.aws_route53_zone.main[0].zone_id
  name    = "www.${var.domain_name}"
  type    = "CNAME"
  ttl     = 300
  records = [var.domain_name]
}
