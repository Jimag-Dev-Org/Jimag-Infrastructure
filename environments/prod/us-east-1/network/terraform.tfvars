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

# Every AWS API the cluster calls, reached privately. NAT stays for the
# third-party charts and images (GitHub Pages, quay.io), which no endpoint
# covers. 14 endpoints x 3 AZs is ~$0.42/hour (~$307/month) — the price of
# keeping AWS traffic off the internet path. Enterprises cut it by sharing one
# set of endpoints across many VPCs from a central networking account.
interface_endpoints = [
  "sts",                  # IRSA: every pod's AWS identity starts here
  "eks-auth",             # EKS Pod Identity
  "eks",                  # Karpenter reads the cluster
  "ecr.api",              # image pull auth; layers come via the S3 gateway
  "ecr.dkr",              # image manifests
  "ec2",                  # Karpenter launches nodes; the VPC CNI attaches ENIs
  "sqs",                  # Karpenter spot-interruption queue
  "elasticloadbalancing", # AWS Load Balancer Controller
  "kms",                  # decrypting anything under the platform key
  "secretsmanager",       # External Secrets: the database credential
  "ssm",                  # parameters, and Session Manager instead of SSH
  "ssmmessages",          # Session Manager shell channel
  "ec2messages",          # Session Manager agent channel
  "logs",                 # Fluent Bit shipping container logs
]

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
