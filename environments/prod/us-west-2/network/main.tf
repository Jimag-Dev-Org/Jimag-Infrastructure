# Foundational regional resources: the encryption key, the VPC, and (in
# production) the ACM certificate.
#
# KMS lives here rather than in the data layer because every subsequent layer
# encrypts its published SSM parameters with it, including this one. It has to
# exist first.

data "aws_ssm_parameter" "ci_apply_role_arn" {
  name = "/jimag/iam/ci-apply-role-arn"
}

data "aws_ssm_parameter" "workload_boundary_arn" {
  name = "/jimag/iam/workload-boundary-arn"
}

module "kms" {
  source = "../../../../modules/kms"

  name        = "${var.name_prefix}-platform"
  description = "Encrypts SSM, RDS, S3, ECR and Kubernetes secrets for ${var.name_prefix}."

  service_principals = [
    "ssm.${var.aws_region}.amazonaws.com",
    "rds.${var.aws_region}.amazonaws.com",
    "s3.${var.aws_region}.amazonaws.com",
    "ecr.${var.aws_region}.amazonaws.com",
    "eks.${var.aws_region}.amazonaws.com",
  ]

  administrator_arns      = [data.aws_ssm_parameter.ci_apply_role_arn.value]
  deletion_window_in_days = var.kms_deletion_window_in_days

  # The images bucket is SSE-KMS and served through CloudFront OAC, which needs
  # its own decrypt grant on the key. See modules/kms.
  allow_cloudfront_decrypt = true

  # Flow-log and workload log groups, and the encrypted alarm topic.
  allow_cloudwatch_logs   = true
  allow_cloudwatch_alarms = true
}

module "network" {
  source = "../../../../modules/network"

  name_prefix  = var.name_prefix
  cluster_name = "${var.name_prefix}-eks"

  vpc_cidr           = var.vpc_cidr
  az_count           = var.az_count
  single_nat_gateway = var.single_nat_gateway
  enable_nat_gateway = var.enable_nat_gateway

  interface_endpoints              = var.interface_endpoints
  restrict_s3_endpoint             = var.restrict_s3_endpoint
  s3_endpoint_external_bucket_arns = var.s3_endpoint_external_bucket_arns

  enable_flow_logs        = var.enable_flow_logs
  flow_log_retention_days = var.flow_log_retention_days
  kms_key_arn             = module.kms.key_arn

  permissions_boundary_arn = data.aws_ssm_parameter.workload_boundary_arn.value
}

# ACM is regional, so each production region validates its own certificate
# against the single hosted zone. Dev terminates TLS with cert-manager behind
# ingress-nginx and needs none.
data "aws_ssm_parameter" "hosted_zone_id" {
  count = var.enable_acm_certificate ? 1 : 0
  name  = "/jimag/dns/hosted-zone-id"
}

module "certificate" {
  source = "../../../../modules/dns-cert"
  count  = var.enable_acm_certificate ? 1 : 0

  hosted_zone_id            = data.aws_ssm_parameter.hosted_zone_id[0].value
  domain_name               = var.certificate_domain_name
  subject_alternative_names = var.certificate_alternative_names
}

# CloudWatch log groups and the alarm topic. The Prometheus and Fluent Bit
# workloads are ArgoCD Applications; what Terraform owns is where they write to.
module "observability" {
  source = "../../../../modules/observability"

  name_prefix                 = var.name_prefix
  kms_key_arn                 = module.kms.key_arn
  workload_log_retention_days = var.workload_log_retention_days
  alarm_email                 = var.alarm_email
}

# Published for every layer that follows. ARNs and identifiers, never secrets.
locals {
  published = merge(
    {
      "/${var.name_prefix}/kms/key-arn"             = module.kms.key_arn
      "/${var.name_prefix}/network/vpc-id"          = module.network.vpc_id
      "/${var.name_prefix}/network/vpc-cidr"        = module.network.vpc_cidr_block
      "/${var.name_prefix}/network/private-subnets" = join(",", module.network.private_subnet_ids)
      "/${var.name_prefix}/network/public-subnets"  = join(",", module.network.public_subnet_ids)

      # Read by the identity layer to scope the Fluent Bit role to this group.
      "/${var.name_prefix}/observability/log-group-arn" = module.observability.workload_log_group_arn
    },
    var.enable_acm_certificate ? {
      "/${var.name_prefix}/acm/certificate-arn" = module.certificate[0].certificate_arn
    } : {}
  )
}

resource "aws_ssm_parameter" "published" {
  for_each = local.published

  name        = each.key
  type        = "SecureString"
  value       = each.value
  key_id      = module.kms.key_arn
  description = "Published by the network layer for ${var.name_prefix}."
}
