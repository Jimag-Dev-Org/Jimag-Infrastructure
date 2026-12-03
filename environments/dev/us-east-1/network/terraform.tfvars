environment = "dev"
aws_region  = "us-east-1"
name_prefix = "jimag-dev"
owner       = "platform"

vpc_cidr = "10.0.0.0/16"

# Two AZs and a shared NAT gateway. Saves roughly $32/month and makes that AZ a
# single point of failure for all egress, which is acceptable in dev and is not
# in production.
az_count           = 2
single_nat_gateway = true

flow_log_retention_days     = 14
kms_deletion_window_in_days = 7

# Dev terminates TLS with cert-manager behind ingress-nginx, so no ACM.
enable_acm_certificate = false

# Dev reaches AWS APIs through its NAT — the cheap pattern, kept deliberately
# as a contrast to prod. The S3 endpoint lockdown is still on (module default)
# so that if it blocks a registry, dev finds out before prod does.
interface_endpoints = []
