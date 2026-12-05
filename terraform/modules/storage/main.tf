terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

################################################################################
# Storage Module - AWS EBS
################################################################################

data "aws_instance" "main" {
  instance_id = var.instance_id
}

resource "aws_ebs_volume" "main" {
  availability_zone = data.aws_instance.main.availability_zone
  size              = var.storage_size_gb
  type              = "gp3"
  iops              = 3000
  throughput        = 125
  encrypted         = true

  tags = merge(var.tags, {
    Name = "${var.project_name}-volume"
  })
}

resource "aws_volume_attachment" "main" {
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.main.id
  instance_id = var.instance_id
}

# IAM role for DLM snapshot backups
resource "aws_iam_role" "dlm" {
  count = var.enable_backup ? 1 : 0
  name  = "AWSDataLifecycleManagerDefaultRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "dlm.amazonaws.com"
        }
      }
    ]
  })

  tags = merge(var.tags, {
    Name = "AWSDataLifecycleManagerDefaultRole"
  })
}

resource "aws_iam_role_policy_attachment" "dlm" {
  count      = var.enable_backup ? 1 : 0
  role       = aws_iam_role.dlm[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSDataLifecycleManagerServiceRole"
}

resource "aws_dlm_lifecycle_policy" "main" {
  count              = var.enable_backup ? 1 : 0
  description        = "Backup policy for ${var.project_name}"
  execution_role_arn = aws_iam_role.dlm[0].arn
  state              = "ENABLED"

  policy_details {
    resource_types = ["VOLUME"]

    target_tags = merge(var.tags, {
      Name = "${var.project_name}-volume"
    })

    schedule {
      name = "Daily Snapshots"

      create_rule {
        interval      = 24
        interval_unit = "HOURS"
        times         = ["03:00"]
      }

      retain_rule {
        count = var.backup_retention
      }

      tags_to_add = merge(var.tags, {
        Name = "${var.project_name}-snapshot"
      })

      copy_tags = true
    }
  }
}
