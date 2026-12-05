terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

################################################################################
# COMPUTE MODULE — EC2 instance + SSH key pair + Elastic IP
#
# WHAT IT CREATES (5 resources):
#   1. data.aws_ami.ubuntu — looks up the latest official Canonical Ubuntu
#      24.04 (Noble) amd64 server AMI (gp3 variant) — never a hardcoded ID
#   2. aws_key_pair.main  — EC2 key pair from the ssh_public_key variable
#      (only when a key is provided; required for SSH access)
#   3. aws_instance.main  — the EC2 instance: t3.* type via instance-type map,
#      gp3 root disk, user_data cloud-init (Docker install), CloudWatch
#      monitoring enabled
#   4. aws_eip.main       — Elastic IP attached to the instance (static
#      public IP that survives stop/start; 3.140.157.247 in production)
#
# Production: t3.large, us-east-2, EIP 3.140.157.247.
################################################################################

# 1. AMI LOOKUP — latest Ubuntu 24.04 LTS published by Canonical (owner ID
#    099720109477). Filters: gp3 HVM image, amd64. Re-running picks up new
#    AMI builds automatically.
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# 2. SSH KEY PAIR — created ONLY if ssh_public_key is set (count trick).
#    Without a key pair, SSH access to the instance is impossible.
resource "aws_key_pair" "main" {
  count      = var.ssh_public_key != "" ? 1 : 0
  key_name   = "${var.project_name}-key"
  public_key = var.ssh_public_key

  tags = merge(var.tags, {
    Name = "${var.project_name}-key"
  })
}

# 3. THE EC2 INSTANCE
resource "aws_instance" "main" {
  ami                         = data.aws_ami.ubuntu.id          # latest Ubuntu 24.04
  instance_type               = local.resolved_instance_type     # "large" → t3.large
  subnet_id                   = var.subnet_id                    # from networking module
  security_groups             = [var.security_group_id]          # SSH/HTTP/HTTPS
  associate_public_ip_address = var.enable_public_ip             # public subnet IP
  key_name                    = var.ssh_public_key != "" ? aws_key_pair.main[0].key_name : null

  root_block_device {
    volume_type = "gp3"           # modern SSD volume type (cheaper than io2, faster than gp2 baseline)
    volume_size = var.disk_size_gb # 50 GB by default
  }

  user_data = base64decode(var.user_data)   # cloud-init: Docker + Compose install (scripts/user_data.sh)

  tags = merge(var.tags, {
    Name = var.instance_name
  })

  monitoring = true   # CloudWatch detailed (1-min) monitoring for the instance
}

# 4. ELASTIC IP — static public IP attached to the instance. Keeps the IP
#    stable across stop/start (a normal public IP would change).
resource "aws_eip" "main" {
  count    = var.enable_public_ip ? 1 : 0
  instance = aws_instance.main.id
  domain   = "vpc"

  tags = merge(var.tags, {
    Name = "${var.instance_name}-eip"
  })

  depends_on = [aws_instance.main]
}
