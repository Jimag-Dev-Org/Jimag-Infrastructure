variable "environment" {
  description = "Environment name, e.g. dev or prod."
  type        = string
  nullable    = false
}

variable "aws_region" {
  description = "Region this root operates in."
  type        = string
  nullable    = false
}

variable "name_prefix" {
  description = "Prefix shared by every resource in this environment and region."
  type        = string
  nullable    = false
}

variable "owner" {
  description = "Team accountable for these resources."
  type        = string
  default     = "platform"
}

variable "db_instance_class" {
  description = "RDS instance class."
  type        = string
  default     = "db.t3.micro"
}

variable "db_allocated_storage" {
  description = "Initial storage, GiB."
  type        = number
  default     = 20
}

variable "db_max_allocated_storage" {
  description = "Storage autoscaling ceiling."
  type        = number
  default     = 100
}

variable "db_multi_az" {
  description = "Synchronous standby in a second AZ."
  type        = bool
  default     = true
}

variable "db_backup_retention_period" {
  description = "Days of automated backups. Also the PITR window, so an RPO decision."
  type        = number
  default     = 7
}

variable "db_deletion_protection" {
  description = "Refuse to delete the instance."
  type        = bool
  default     = true
}

variable "db_skip_final_snapshot" {
  description = "Skip the snapshot taken on deletion."
  type        = bool
  default     = false
}

variable "images_bucket_force_destroy" {
  description = "Allow destroying a non-empty bucket."
  type        = bool
  default     = false
}

variable "ecr_repository_names" {
  description = "Logical repository names; the prefix is applied by the module."
  type        = list(string)
  default     = []
}



# --- Disaster recovery ------------------------------------------------------

variable "peer_region" {
  description = "The paired region. For the primary this is the DR region; for DR it is the primary. Unused in dev."
  type        = string
  default     = "us-west-2"
}

variable "peer_name_prefix" {
  description = "Name prefix of the paired environment, used to locate its published parameters."
  type        = string
  default     = null
}

variable "enable_images_replication" {
  description = <<-EOT
    Replicate the images bucket to the peer region. Set in the PRIMARY only.

    S3 replication configuration lives on the source bucket, so this is the one
    place the primary necessarily references a DR resource. It is a reference to
    an ARN, not an operational dependency: if DR is unavailable, primary keeps
    serving and objects queue for replication.
  EOT
  type        = bool
  default     = false
}

variable "enable_dr_replica" {
  description = "Create the database as a cross-region read replica of the peer. Set in the DR region only."
  type        = bool
  default     = false
}

variable "images_domain_name" {
  description = "Public hostname for car photos (CloudFront). null skips the CDN."
  type        = string
  default     = null
}
