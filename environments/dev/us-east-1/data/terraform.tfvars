environment = "dev"
aws_region  = "us-east-1"
name_prefix = "jimag-dev"
owner       = "platform"

db_instance_class        = "db.t3.micro"
db_allocated_storage     = 20
db_max_allocated_storage = 100

# Relaxed durability, deliberately. Dev is meant to be destroyed and rebuilt.
db_multi_az                = false
db_backup_retention_period = 3
db_deletion_protection     = false
db_skip_final_snapshot     = true

images_bucket_force_destroy = true

# Images live in the shared registry in the global root.
ecr_repository_names = []

# Dev has no paired region. The peer provider is configured but every read that
# uses it is disabled.
peer_region               = "us-west-2"
enable_images_replication = false
enable_dr_replica         = false

# Photos are served from CloudFront; the bucket itself stays private.
images_domain_name = "images.dev.jimagcars.com"
