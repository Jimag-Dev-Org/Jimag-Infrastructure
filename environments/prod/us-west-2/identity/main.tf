# IRSA roles and cluster access entries. Depends on platform for the OIDC
# provider and on data for the resource ARNs it scopes against.

data "aws_caller_identity" "current" {}

data "aws_ssm_parameter" "kms_key_arn" {
  name = "/${var.name_prefix}/kms/key-arn"
}

data "aws_ssm_parameter" "cluster_name" {
  name = "/${var.name_prefix}/eks/cluster-name"
}

data "aws_ssm_parameter" "oidc_provider_arn" {
  name = "/${var.name_prefix}/eks/oidc-provider-arn"
}

data "aws_ssm_parameter" "oidc_issuer_url" {
  name = "/${var.name_prefix}/eks/oidc-issuer-url"
}

data "aws_ssm_parameter" "workload_boundary_arn" {
  name = "/jimag/iam/workload-boundary-arn"
}

data "aws_ssm_parameter" "ci_apply_role_arn" {
  name = "/jimag/iam/ci-apply-role-arn"
}

data "aws_ssm_parameter" "images_bucket_arn" {
  name = "/${var.name_prefix}/images/bucket-arn"
}

data "aws_ssm_parameter" "workload_log_group_arn" {
  name = "/${var.name_prefix}/observability/log-group-arn"
}

data "aws_ssm_parameter" "db_instance_arn" {
  name = "/${var.name_prefix}/inventory/db/instance-arn"
}

# SSM values are wrapped in nonsensitive(): the parameters are SecureString as a
# blanket policy, but IDs and ARNs are not secrets, and Terraform refuses to
# key for_each or count on anything marked sensitive.
module "identity" {
  source = "../../../../modules/identity"

  name_prefix              = var.name_prefix
  cluster_name             = nonsensitive(data.aws_ssm_parameter.cluster_name.value)
  oidc_provider_arn        = nonsensitive(data.aws_ssm_parameter.oidc_provider_arn.value)
  oidc_issuer_url          = nonsensitive(data.aws_ssm_parameter.oidc_issuer_url.value)
  permissions_boundary_arn = nonsensitive(data.aws_ssm_parameter.workload_boundary_arn.value)

  images_bucket_arn      = nonsensitive(data.aws_ssm_parameter.images_bucket_arn.value)
  db_instance_arn        = nonsensitive(data.aws_ssm_parameter.db_instance_arn.value)
  ssm_parameter_prefix   = "/${var.name_prefix}"
  workload_log_group_arn = nonsensitive(data.aws_ssm_parameter.workload_log_group_arn.value)
  kms_key_arn            = nonsensitive(data.aws_ssm_parameter.kms_key_arn.value)

  enable_alb_controller = var.enable_alb_controller

  # The apply role, plus named people (human_cluster_admin_users). Never the
  # plan role: it is reachable from a pull request, and cluster read access
  # includes reading every Secret.
  cluster_admin_principal_arns = concat(
    [nonsensitive(data.aws_ssm_parameter.ci_apply_role_arn.value)],
    [for u in var.human_cluster_admin_users : "arn:aws:iam::${data.aws_caller_identity.current.account_id}:user/${u}"],
  )
}

# Published so the GitOps repository can annotate ServiceAccounts without
# anyone copying an ARN by hand.
resource "aws_ssm_parameter" "published" {
  for_each = merge(
    {
      "/${var.name_prefix}/irsa/external-secrets-role-arn" = module.identity.external_secrets_role_arn
      "/${var.name_prefix}/irsa/inventory-svc-role-arn"    = module.identity.inventory_svc_role_arn
      "/${var.name_prefix}/irsa/fluent-bit-role-arn"       = module.identity.fluent_bit_role_arn
    },
    var.enable_alb_controller ? {
      "/${var.name_prefix}/irsa/alb-controller-role-arn" = module.identity.alb_controller_role_arn
    } : {}
  )

  name        = each.key
  type        = "SecureString"
  value       = each.value
  key_id      = data.aws_ssm_parameter.kms_key_arn.value
  description = "Published by the identity layer for ${var.name_prefix}."
}
