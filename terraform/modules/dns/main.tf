terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

################################################################################
# DNS Module - AWS Route53
#
# Only active when dns_provider == "route53" AND a matching hosted zone
# exists in this account. The cloud-stacks.com zone lives on Cloudflare,
# so the production deployment uses dns_provider = "none" and the A record
# is managed in the Cloudflare dashboard instead.
################################################################################

data "aws_route53_zone" "main" {
  count = var.dns_provider == "route53" ? 1 : 0
  name  = "${var.domain_name}."
}

resource "aws_route53_record" "main" {
  count   = var.dns_provider == "route53" ? 1 : 0
  zone_id = data.aws_route53_zone.main[0].zone_id
  name    = var.domain_name
  type    = "A"
  ttl     = 300
  records = [var.public_ip]
}

resource "aws_route53_record" "www" {
  count   = var.dns_provider == "route53" ? 1 : 0
  zone_id = data.aws_route53_zone.main[0].zone_id
  name    = "www.${var.domain_name}"
  type    = "CNAME"
  ttl     = 300
  records = [var.domain_name]
}
