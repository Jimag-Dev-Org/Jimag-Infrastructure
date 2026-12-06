environment = "prod"
aws_region  = "us-west-2"
name_prefix = "jimag-prod-dr"
owner       = "platform"

# Pilot light: the bucket and registries exist and receive replicated data
# continuously. The database here is a read replica of the primary, created by
# the dr-replica configuration rather than as a standalone instance.
db_instance_class        = "db.t4g.medium"
db_allocated_storage     = 100
db_max_allocated_storage = 500

db_multi_az                = false
db_backup_retention_period = 14
db_deletion_protection     = true
db_skip_final_snapshot     = false

images_bucket_force_destroy = false

# Images live in the shared registry in the global root.
ecr_repository_names = []

# The database here is a cross-region read replica of the primary, so the
# primary's data layer must be applied first.
peer_region      = "us-east-1"
peer_name_prefix = "jimag-prod"

enable_dr_replica = true

# Replication is configured on the SOURCE bucket, which lives in the primary.
# This region only receives.
enable_images_replication = false
