environment = "prod"
aws_region  = "us-west-2"
name_prefix = "jimag-prod-dr"
owner       = "platform"

vpc_cidr = "10.20.0.0/16"

# Identical shape to the primary. DR that is smaller than production is DR that
# fails the moment you need it.
az_count           = 3
single_nat_gateway = false

flow_log_retention_days     = 90
kms_deletion_window_in_days = 30

# ACM is regional: this region needs its own certificate, validated against the
# same hosted zone.
enable_acm_certificate        = true
certificate_domain_name       = "jimagcars.com"
certificate_alternative_names = ["www.jimagcars.com"]
