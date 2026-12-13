variable "name_prefix" {
  description = "Prefix for every resource name, e.g. jimag-prod."
  type        = string
  nullable    = false
}

variable "kms_key_arn" {
  description = "CMK encrypting RDS storage, S3 objects, ECR images and SSM parameters."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:kms:", var.kms_key_arn))
    error_message = "kms_key_arn must be a full KMS key ARN."
  }
}

variable "vpc_id" {
  description = "VPC the database lives in."
  type        = string
  nullable    = false
}

variable "private_subnet_ids" {
  description = "Private subnets for the DB subnet group. At least two, in different AZs — RDS requires it even for single-AZ instances."
  type        = list(string)
  nullable    = false

  validation {
    condition     = length(var.private_subnet_ids) >= 2
    error_message = "RDS requires a subnet group spanning at least two availability zones."
  }
}

variable "database_client_cidrs" {
  description = "CIDRs permitted to reach Postgres. Normally just the VPC CIDR — pass module.network.vpc_cidr_block, never a literal."
  type        = list(string)
  nullable    = false
}

# --- Database sizing and durability ----------------------------------------

variable "db_name" {
  description = "Initial database name."
  type        = string
  default     = "jimag_inventory"
}

variable "db_username" {
  description = "Master username. The PASSWORD is generated and rotated by RDS and never passes through Terraform."
  type        = string
  default     = "jimag_admin"
}

variable "db_engine_version" {
  description = <<-EOT
    Postgres major version, e.g. "17". Major only: AWS retires minor versions,
    so an exact minor pin eventually fails to create, and it fights
    auto_minor_version_upgrade, which patches the minor during the maintenance
    window. Major upgrades stay deliberate because they change this value.
  EOT
  type        = string
  default     = "17"

  validation {
    condition     = can(regex("^[0-9]+$", var.db_engine_version))
    error_message = "db_engine_version must be a major version only, e.g. \"17\"."
  }
}

variable "db_instance_class" {
  description = "Instance class."
  type        = string
  default     = "db.t3.micro"
}

variable "db_allocated_storage" {
  description = "Initial storage in GiB."
  type        = number
  default     = 20
}

variable "db_max_allocated_storage" {
  description = "Ceiling for storage autoscaling. 0 disables it."
  type        = number
  default     = 100
}

variable "db_multi_az" {
  description = "Synchronous standby in a second AZ. Roughly doubles cost and is the difference between an AZ failure being a blip and being an outage."
  type        = bool
  default     = true
}

variable "db_backup_retention_period" {
  description = "Days of automated backups. This is also the window in which point-in-time recovery is possible, so it is an RPO decision."
  type        = number
  default     = 7

  validation {
    condition     = var.db_backup_retention_period >= 1
    error_message = "Backup retention of 0 disables automated backups AND point-in-time recovery, and blocks read replicas."
  }
}

variable "db_deletion_protection" {
  description = "Refuse to delete the instance. Should be true anywhere data matters."
  type        = bool
  default     = true
}

variable "db_skip_final_snapshot" {
  description = "Skip the snapshot taken on deletion. true means deletion is irreversible."
  type        = bool
  default     = false
}

variable "db_monitoring_interval" {
  description = "Enhanced monitoring granularity in seconds. 0 disables it. 60 is the usual production setting — OS-level metrics are what distinguish a slow query from a starved instance."
  type        = number
  default     = 60

  validation {
    condition     = contains([0, 1, 5, 10, 15, 30, 60], var.db_monitoring_interval)
    error_message = "db_monitoring_interval must be 0, 1, 5, 10, 15, 30 or 60."
  }
}

variable "db_performance_insights_enabled" {
  description = "Performance Insights. Free for 7 days of retention and the difference between diagnosing a slow query and guessing."
  type        = bool
  default     = true
}

# --- Object storage ---------------------------------------------------------

variable "images_bucket_force_destroy" {
  description = "Allow destroying a non-empty bucket. Dev convenience; never true where data matters."
  type        = bool
  default     = false
}

variable "images_noncurrent_version_expiration_days" {
  description = "Days before a superseded object version is expired. Versioning without expiry grows without bound."
  type        = number
  default     = 30
}

# --- Container registry -----------------------------------------------------

variable "ecr_repository_names" {
  description = "Logical repository names. The prefix is applied here, so pass [\"inventory-svc\"] and get jimag-prod-inventory-svc."
  type        = list(string)
  default     = []
}

variable "enable_cloudfront_access" {
  description = <<-EOT
    Grant cloudfront_distribution_arn read access to the bucket.

    A separate flag because the distribution ARN is unknown until the CDN is
    created, and count must be known at plan time.
  EOT
  type        = bool
  default     = false
}

variable "cloudfront_distribution_arn" {
  description = <<-EOT
    Distribution allowed to read objects, or null.

    The bucket blocks all public access, so this is the ONLY way an image
    becomes reachable from a browser without a presigned URL.
  EOT
  type        = string
  default     = null
}

# --- Disaster recovery ------------------------------------------------------

variable "source_db_instance_arn" {
  description = <<-EOT
    ARN of a primary database to replicate from. When set, this module creates a
    cross-region READ REPLICA instead of a standalone instance.

    A replica inherits engine, credentials and database name from its source, so
    db_name, db_username and the managed-password settings do not apply.
  EOT
  type        = string
  default     = null
}

# --- Cross-region replication (set only in the PRIMARY root) ----------------

variable "replicate_images_to_bucket_arn" {
  description = <<-EOT
    Destination bucket ARN for S3 cross-region replication, or null.

    Set this ONLY in the primary region's root. Dependency runs one way: DR may
    depend on primary, primary must never depend on DR, or a DR problem blocks a
    primary apply.
  EOT
  type        = string
  default     = null
}

variable "replication_destination_kms_key_arn" {
  description = "CMK in the destination region for replicated objects. Required when replication is enabled — KMS keys are regional."
  type        = string
  default     = null
}

variable "permissions_boundary_arn" {
  description = "Permissions boundary for the RDS monitoring and S3 replication roles. CI can only create roles that carry the workload boundary."
  type        = string
  default     = null
}
