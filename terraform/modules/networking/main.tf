terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

################################################################################
# NETWORKING MODULE — VPC + subnet + internet + security group
#
# WHAT IT CREATES (7 resources):
#   1. aws_vpc.main                — the VPC (10.0.0.0/16), DNS enabled
#   2. aws_internet_gateway.main   — gateway to the public internet
#   3. aws_subnet.main             — public subnet (10.0.1.0/24) in AZ-1
#   4. aws_route_table.main        — default route 0.0.0.0/0 → IGW
#   5. aws_route_table_association — wires the subnet to the route table
#   6. aws_security_group.main     — SSH/HTTP/HTTPS ingress, all egress
#   7. data.aws_availability_zones — AZ lookup for the subnet
#
# The security group only opens 22 (SSH), 80 (HTTP), and 443 (HTTPS) — that's
# why Prometheus :9090 / Grafana :3001 / Alertmanager :9093 are unreachable
# from the internet.
################################################################################

# 1. THE VPC — DNS hostnames/support so instances get resolvable names
resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = merge(var.tags, {
    Name = "${var.project_name}-vpc"
  })
}

# 2. INTERNET GATEWAY — gives the VPC a path to the internet
resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = merge(var.tags, {
    Name = "${var.project_name}-igw"
  })
}

# 3. PUBLIC SUBNET — in the first available AZ; instances launched here get
#    a public IP automatically
resource "aws_subnet" "main" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.subnet_cidr
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true

  tags = merge(var.tags, {
    Name = "${var.project_name}-subnet"
  })
}

# 4. ROUTE TABLE — sends all outbound traffic (0.0.0.0/0) to the IGW
resource "aws_route_table" "main" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = merge(var.tags, {
    Name = "${var.project_name}-rt"
  })
}

# 5. ASSOCIATION — applies the route table to the subnet
resource "aws_route_table_association" "main" {
  subnet_id      = aws_subnet.main.id
  route_table_id = aws_route_table.main.id
}

# 6. SECURITY GROUP — the instance's firewall
resource "aws_security_group" "main" {
  name        = "${var.project_name}-sg"
  description = "Security group for ${var.project_name}"
  vpc_id      = aws_vpc.main.id

  # SSH (22) — one rule per CIDR in allowed_ssh_cidr (dynamic block)
  dynamic "ingress" {
    for_each = var.allowed_ssh_cidr
    content {
      from_port   = 22
      to_port     = 22
      protocol    = "tcp"
      cidr_blocks = [ingress.value]
    }
  }

  # HTTP (80) — nginx + ACME challenges
  dynamic "ingress" {
    for_each = var.allowed_http_cidr
    content {
      from_port   = 80
      to_port     = 80
      protocol    = "tcp"
      cidr_blocks = [ingress.value]
    }
  }

  # HTTPS (443) — Cloudflare → origin traffic
  dynamic "ingress" {
    for_each = var.allowed_https_cidr
    content {
      from_port   = 443
      to_port     = 443
      protocol    = "tcp"
      cidr_blocks = [ingress.value]
    }
  }

  # ALL egress — the server can reach out (apt, Docker Hub, Let's Encrypt…)
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, {
    Name = "${var.project_name}-sg"
  })
}

# 7. AZ LOOKUP — the first availability zone in the region
data "aws_availability_zones" "available" {
  state = "available"
}
