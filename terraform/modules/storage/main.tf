terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

################################################################################
# STORAGE MODULE — EBS data volume + attachment + DLM snapshot backups
#
# WHAT IT CREATES (4-6 resources):
#   1. data.aws_instance.main     — looks up the instance (to get its AZ)
#   2. aws_ebs_volume.main        — 100GB gp3 encrypted volume (same AZ!)
#   3. aws_volume_attachment.main — attaches it as /dev/sdf
#   4. aws_iam_role.dlm           — IAM role for Data Lifecycle Manager
#      (+ policy attachment) — only when enable_backup = true
#   5. aws_dlm_lifecycle_policy   — daily 03:00 snapshots of the volume,
#      keeping the last 30
#
# NOTE: the volume's AZ MUST match the instance's AZ (EBS volumes can only
# attach within the same AZ) — that's why the data lookup runs first.
################################################################################

# 1. INSTANCE LOOKUP — fetch the instance's availability zone
data "aws_instance" "main" {
  instance_id = var.instance_id
}

# 2. THE DATA VOLUME — gp3 with 3000 IOPS / 125 MB/s baseline, encrypted at
#    rest. Created in the SAME AZ as the instance (required to attach).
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

# 3. ATTACHMENT — the volume shows up in the instance as /dev/sdf
#    (user_data.sh formats and mounts it at /mnt/data when detected)
resource "aws_volume_attachment" "main" {
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.main.id
  instance_id = var.instance_id
}

# 4. IAM ROLE FOR DLM — the Data Lifecycle Manager service needs a role that
#    can create/delete snapshots (AWSDataLifecycleManagerServiceRole policy)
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

# 5. DLM LIFECYCLE POLICY — automated daily snapshots at 03:00 of every
#    volume tagged with target_tags, keeping the last 30 (≈1 month).
#    Snapshots are incremental in AWS (only changed blocks are stored).
resource "aws_dlm_lifecycle_policy" "main" {
  count              = var.enable_backup ? 1 : 0
  description        = "Backup policy for ${var.project_name}"
  execution_role_arn = aws_iam_role.dlm[0].arn
  state              = "ENABLED"

  policy_details {
    resource_types = ["VOLUME"]

    # Targets the volume created above (matched by tags)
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
