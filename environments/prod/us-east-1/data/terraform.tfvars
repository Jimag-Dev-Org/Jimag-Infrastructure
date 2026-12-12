environment = "prod"
aws_region  = "us-east-1"
name_prefix = "jimag-prod"
owner       = "platform"

db_instance_class        = "db.t4g.medium"
db_allocated_storage     = 100
db_max_allocated_storage = 500

db_multi_az                = true
db_backup_retention_period = 14
db_deletion_protection     = true
db_skip_final_snapshot     = false

images_bucket_force_destroy = false

# Images live in the shared registry in the global root.
ecr_repository_names = []

# Replication is configured here, in the primary, and nowhere else. The DR
# network layer must be applied first so its KMS key exists — see
# docs/dr/strategy.md.
peer_region               = "us-west-2"
peer_name_prefix          = "jimag-prod-dr"
enable_images_replication = true

# This is the source database, not a replica.
enable_dr_replica = false

# Photos are served from CloudFront; the bucket itself stays private.
images_domain_name = "images.jimagcars.com"
