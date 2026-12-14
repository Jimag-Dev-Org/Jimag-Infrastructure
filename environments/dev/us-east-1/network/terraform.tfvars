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

# Public registries that serve image layers from S3 in this region. Pulls go
# through the restricted S3 gateway endpoint, which refuses any bucket not
# listed here (403 Forbidden on the layer download, ImagePullBackOff).
#   quayio-production-s3            quay.io: ArgoCD, cert-manager, Prometheus
#   prod-registry-k8s-io-us-east-1  registry.k8s.io: ingress-nginx, kube-state-metrics
#   docker-images-prod              docker.io: Grafana
s3_endpoint_external_bucket_arns = [
  "arn:aws:s3:::quayio-production-s3/*",
  "arn:aws:s3:::prod-registry-k8s-io-us-east-1/*",
  "arn:aws:s3:::docker-images-prod/*",
]
