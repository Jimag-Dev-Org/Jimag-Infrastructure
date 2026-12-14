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

# Pilot light: no compute runs here, so nothing needs to get out. That removes
# three NAT gateways and their Elastic IPs (~$0.15/hour) paying for nothing.
# FAILOVER: set enable_nat_gateway = true and copy interface_endpoints from
# prod/us-east-1 BEFORE applying the platform layer, or nodes cannot pull
# images or join the cluster. See docs/dr/strategy.md step 3.
enable_nat_gateway  = false
interface_endpoints = []

# Public registries that serve image layers from S3 in this region. Pulls go
# through the restricted S3 gateway endpoint, which refuses any bucket not
# listed here (403 Forbidden, ImagePullBackOff). quay.io's bucket is in
# us-east-1, so it leaves through NAT and needs no entry here.
#   prod-registry-k8s-io-us-west-2  registry.k8s.io: ingress-nginx, kube-state-metrics
s3_endpoint_external_bucket_arns = [
  "arn:aws:s3:::prod-registry-k8s-io-us-west-2/*",
]
