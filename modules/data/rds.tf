# Postgres for the inventory service. RDS owns the master password; Terraform
# never reads it. See docs/adr/0002-secrets-never-enter-state.md.

resource "aws_db_subnet_group" "this" {
  name       = "${var.name_prefix}-inventory"
  subnet_ids = var.private_subnet_ids

  tags = {
    Name = "${var.name_prefix}-inventory"
  }
}

resource "aws_security_group" "database" {
  name        = "${var.name_prefix}-inventory-db"
  description = "Postgres access for the inventory service"
  vpc_id      = var.vpc_id

  tags = {
    Name = "${var.name_prefix}-inventory-db"
  }

  # Avoids a window where the database is unreachable during a rule change.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "postgres" {
  for_each = toset(var.database_client_cidrs)

  security_group_id = aws_security_group.database.id
  description       = "Postgres from ${each.value}"

  cidr_ipv4   = each.value
  from_port   = 5432
  to_port     = 5432
  ip_protocol = "tcp"
}

# No egress rule by design: the database has no reason to originate outbound
# connections, and backups and replication are AWS-internal.

resource "aws_db_parameter_group" "this" {
  name        = "${var.name_prefix}-inventory-pg${var.db_engine_version}"
  family      = "postgres${var.db_engine_version}"
  description = "Managed by Terraform for ${var.name_prefix}"

  # Turns "the app feels slow" into a list of queries.
  parameter {
    name  = "log_min_duration_statement"
    value = "1000"
  }

  # Prisma negotiates TLS automatically, so this costs nothing.
  parameter {
    name  = "rds.force_ssl"
    value = "1"
    # Static parameter: AWS records it as pending-reboot. Leaving the default
    # (immediate) shows a change on every plan even though nothing differs.
    apply_method = "pending-reboot"
  }

  parameter {
    name  = "log_connections"
    value = "1"
  }

  parameter {
    name  = "log_disconnections"
    value = "1"
  }

  lifecycle {
    create_before_destroy = true
  }
}

locals {
  # A read replica inherits engine, credentials and database name from its
  # source. Setting them here is not merely redundant -- RDS rejects it.
  is_replica = var.source_db_instance_arn != null
}

# Enhanced monitoring publishes OS-level metrics through a service role.
data "aws_iam_policy_document" "rds_monitoring_assume" {
  count = var.db_monitoring_interval > 0 ? 1 : 0

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["monitoring.rds.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "rds_monitoring" {
  count = var.db_monitoring_interval > 0 ? 1 : 0

  name                 = "${var.name_prefix}-rds-monitoring"
  assume_role_policy   = data.aws_iam_policy_document.rds_monitoring_assume[0].json
  permissions_boundary = var.permissions_boundary_arn
}

resource "aws_iam_role_policy_attachment" "rds_monitoring" {
  count = var.db_monitoring_interval > 0 ? 1 : 0

  role       = aws_iam_role.rds_monitoring[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

resource "aws_db_instance" "this" {
  #checkov:skip=CKV_AWS_157:Multi-AZ is var.db_multi_az, true by default and in all production environments. Dev sets it false deliberately.
  #checkov:skip=CKV_AWS_293:Deletion protection is var.db_deletion_protection, true by default and in production. Dev sets it false so it can be rebuilt.
  identifier = "${var.name_prefix}-inventory-db"

  # Cross-region replica when a source is given, standalone primary otherwise.
  # Same resource address either way, so the roots stay identical and only
  # terraform.tfvars differs.
  replicate_source_db = var.source_db_instance_arn

  engine         = local.is_replica ? null : "postgres"
  engine_version = local.is_replica ? null : var.db_engine_version
  instance_class = var.db_instance_class

  db_name  = local.is_replica ? null : var.db_name
  username = local.is_replica ? null : var.db_username

  # RDS generates, stores and rotates the password. A replica inherits it.
  manage_master_user_password   = local.is_replica ? null : true
  master_user_secret_kms_key_id = local.is_replica ? null : var.kms_key_arn

  allocated_storage     = var.db_allocated_storage
  max_allocated_storage = var.db_max_allocated_storage > 0 ? var.db_max_allocated_storage : null
  storage_type          = "gp3"
  storage_encrypted     = true
  kms_key_id            = var.kms_key_arn

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.database.id]
  parameter_group_name   = aws_db_parameter_group.this.name
  port                   = 5432
  publicly_accessible    = false

  # A cross-region replica must be encrypted with a key in ITS OWN region.
  multi_az                = var.db_multi_az
  backup_retention_period = var.db_backup_retention_period
  backup_window           = "03:00-04:00"
  maintenance_window      = "sun:04:30-sun:05:30"
  copy_tags_to_snapshot   = true

  deletion_protection       = var.db_deletion_protection
  skip_final_snapshot       = var.db_skip_final_snapshot
  final_snapshot_identifier = var.db_skip_final_snapshot ? null : "${var.name_prefix}-inventory-final-${formatdate("YYYYMMDDhhmmss", timestamp())}"

  monitoring_interval = var.db_monitoring_interval
  monitoring_role_arn = var.db_monitoring_interval > 0 ? aws_iam_role.rds_monitoring[0].arn : null

  performance_insights_enabled          = var.db_performance_insights_enabled
  performance_insights_kms_key_id       = var.db_performance_insights_enabled ? var.kms_key_arn : null
  performance_insights_retention_period = var.db_performance_insights_enabled ? 7 : null

  # Without this the parameter group settings above go to an unreadable log.
  enabled_cloudwatch_logs_exports = ["postgresql", "upgrade"]

  auto_minor_version_upgrade = true
  apply_immediately          = false

  lifecycle {
    ignore_changes = [
      # Recomputed each plan by timestamp(); would show a permanent diff.
      final_snapshot_identifier,
    ]
  }
}
