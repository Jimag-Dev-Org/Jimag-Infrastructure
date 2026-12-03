environment = "prod"
aws_region  = "us-east-1"
name_prefix = "jimag-prod"
owner       = "platform"

# Must not overlap dev (10.0.0.0/16) or DR (10.20.0.0/16). Overlapping ranges
# block any future peering or transit gateway.
vpc_cidr = "10.10.0.0/16"

az_count           = 3
single_nat_gateway = false

flow_log_retention_days     = 90
kms_deletion_window_in_days = 30

enable_acm_certificate        = true
certificate_domain_name       = "jimagcars.com"
certificate_alternative_names = ["www.jimagcars.com"]
