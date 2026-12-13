# The EKS cluster. Installs nothing into it — that is the gitops layer.

data "aws_ssm_parameter" "kms_key_arn" {
  name = "/${var.name_prefix}/kms/key-arn"
}

data "aws_ssm_parameter" "vpc_id" {
  name = "/${var.name_prefix}/network/vpc-id"
}

data "aws_ssm_parameter" "private_subnets" {
  name = "/${var.name_prefix}/network/private-subnets"
}

# Cluster, node and Karpenter roles carry the platform boundary: they need
# compute and networking, which the workload boundary rightly does not allow.
data "aws_ssm_parameter" "platform_boundary_arn" {
  name = "/jimag/iam/platform-boundary-arn"
}

# SSM values are wrapped in nonsensitive(): the parameters are SecureString as a
# blanket policy, but IDs and ARNs are not secrets, and Terraform refuses to
# key for_each or count on anything marked sensitive.
module "platform" {
  source = "../../../../modules/platform"

  name_prefix              = var.name_prefix
  kubernetes_version       = var.kubernetes_version
  vpc_id                   = nonsensitive(data.aws_ssm_parameter.vpc_id.value)
  private_subnet_ids       = split(",", nonsensitive(data.aws_ssm_parameter.private_subnets.value))
  kms_key_arn              = nonsensitive(data.aws_ssm_parameter.kms_key_arn.value)
  permissions_boundary_arn = nonsensitive(data.aws_ssm_parameter.platform_boundary_arn.value)

  endpoint_public_access       = var.endpoint_public_access
  endpoint_public_access_cidrs = var.endpoint_public_access_cidrs

  node_instance_types = var.node_instance_types
  node_capacity_type  = var.node_capacity_type
  node_min_size       = var.node_min_size
  node_max_size       = var.node_max_size
  node_desired_size   = var.node_desired_size

  control_plane_log_retention_days = var.control_plane_log_retention_days
}

# Karpenter provisions everything beyond the small system node group above.
# The NodePool and EC2NodeClass that decide what it provisions live in
# Jimag-GitOps; this is the IAM, the node identity and the interruption queue.
module "karpenter" {
  source = "../../../../modules/karpenter"

  name_prefix              = var.name_prefix
  cluster_name             = module.platform.cluster_name
  oidc_provider_arn        = module.platform.oidc_provider_arn
  oidc_issuer_url          = module.platform.oidc_issuer_url
  permissions_boundary_arn = nonsensitive(data.aws_ssm_parameter.platform_boundary_arn.value)
}

resource "aws_ssm_parameter" "karpenter" {
  for_each = {
    "/${var.name_prefix}/karpenter/controller-role-arn" = module.karpenter.controller_role_arn
    "/${var.name_prefix}/karpenter/node-role-name"      = module.karpenter.node_role_name
    "/${var.name_prefix}/karpenter/interruption-queue"  = module.karpenter.interruption_queue_name
  }

  name        = each.key
  type        = "SecureString"
  value       = each.value
  key_id      = data.aws_ssm_parameter.kms_key_arn.value
  description = "Published by the platform layer for ${var.name_prefix}."
}
