# Postgres, the images bucket, ECR, and the parameters they publish.
#
# Highest blast radius of the five layers. Reads what it needs from SSM rather
# than terraform_remote_state, which would couple this root to another root's
# internal structure.

data "aws_ssm_parameter" "kms_key_arn" {
  name = "/${var.name_prefix}/kms/key-arn"
}

data "aws_ssm_parameter" "workload_boundary_arn" {
  name = "/jimag/iam/workload-boundary-arn"
}

data "aws_ssm_parameter" "vpc_id" {
  name = "/${var.name_prefix}/network/vpc-id"
}

data "aws_ssm_parameter" "vpc_cidr" {
  name = "/${var.name_prefix}/network/vpc-cidr"
}

data "aws_ssm_parameter" "private_subnets" {
  name = "/${var.name_prefix}/network/private-subnets"
}

# --- Cross-region DR wiring -------------------------------------------------
#
# Apply order matters and is not expressed in code:
#
#   1. DR network      creates the DR KMS key
#   2. primary network
#   3. primary data    reads the DR key, creates the source bucket + replication
#   4. DR data         reads the primary database ARN, creates the replica
#
# There is no cycle: primary needs only DR's *network* output, and DR needs only
# primary's *data* output. Documented in docs/dr/strategy.md.

data "aws_ssm_parameter" "peer_kms_key_arn" {
  count    = var.enable_images_replication ? 1 : 0
  provider = aws.peer

  name = "/${var.peer_name_prefix}/kms/key-arn"
}

data "aws_ssm_parameter" "peer_db_instance_arn" {
  count    = var.enable_dr_replica ? 1 : 0
  provider = aws.peer

  name = "/${var.peer_name_prefix}/inventory/db/instance-arn"
}

module "data" {
  source = "../../../../modules/data"

  name_prefix        = var.name_prefix
  kms_key_arn        = data.aws_ssm_parameter.kms_key_arn.value
  vpc_id             = data.aws_ssm_parameter.vpc_id.value
  private_subnet_ids = split(",", data.aws_ssm_parameter.private_subnets.value)

  permissions_boundary_arn = data.aws_ssm_parameter.workload_boundary_arn.value

  # Derived, never a literal. A hardcoded CIDR here silently stops matching the
  # moment the VPC range changes.
  # nonsensitive: the parameter is a SecureString, but a VPC range is not a
  # secret, and for_each cannot key on a sensitive value.
  database_client_cidrs = [nonsensitive(data.aws_ssm_parameter.vpc_cidr.value)]

  db_instance_class          = var.db_instance_class
  db_allocated_storage       = var.db_allocated_storage
  db_max_allocated_storage   = var.db_max_allocated_storage
  db_multi_az                = var.db_multi_az
  db_backup_retention_period = var.db_backup_retention_period
  db_deletion_protection     = var.db_deletion_protection
  db_skip_final_snapshot     = var.db_skip_final_snapshot

  images_bucket_force_destroy = var.images_bucket_force_destroy
  ecr_repository_names        = var.ecr_repository_names

  # Bucket policy grants read to this distribution only.
  enable_cloudfront_access    = var.images_domain_name != null
  cloudfront_distribution_arn = var.images_domain_name == null ? null : module.cdn[0].distribution_arn

  # Cross-region replication is configured only in the primary region. DR may
  # depend on primary; primary must never depend on DR, or a DR problem blocks
  # a primary apply.
  # Derived from the peer's prefix rather than hardcoded: the bucket name is
  # deterministic, so there is nothing to keep in sync by hand.
  replicate_images_to_bucket_arn      = var.enable_images_replication ? "arn:aws:s3:::${var.peer_name_prefix}-car-images" : null
  replication_destination_kms_key_arn = var.enable_images_replication ? data.aws_ssm_parameter.peer_kms_key_arn[0].value : null

  # DR runs a read replica of the primary rather than a standalone database.
  source_db_instance_arn = var.enable_dr_replica ? data.aws_ssm_parameter.peer_db_instance_arn[0].value : null
}
