# GitHub Actions OIDC identities.
#
# Three roles, deliberately separate:
#
#   jimag-gha-tf-plan    read-only, assumable from pull requests
#   jimag-gha-tf-apply   scoped write, assumable only via a GitHub Environment
#   jimag-gha-ecr-push   image push only, for the application repositories
#
# The previous design was a single role holding iam:*, ec2:*, s3:*, kms:* and
# secretsmanager:* on Resource "*", assumable from four public repositories on
# both branch and pull_request subjects, and separately granted cluster-admin on
# EKS. Any workflow in any of those repositories could therefore reach full
# account administration. checkov flagged that one policy under seven distinct
# rules (CKV_AWS_286-290, 355, CKV2_AWS_40).

data "aws_caller_identity" "current" {}

# The OIDC provider is account-level and pre-existing. Read it, never manage it:
# as a resource, a destroy in this root would delete it and break CI for every
# repository in the organisation.
data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

locals {
  account_id      = data.aws_caller_identity.current.account_id
  github_oidc_arn = data.aws_iam_openid_connect_provider.github.arn

  infra_repo_ref = "repo:${var.github_org}/${var.infra_repo}"

  # Plan runs on pull requests and on any branch of the infrastructure repo.
  # Read-only, so a wide branch subject is acceptable here and nowhere else.
  plan_subjects = [
    "${local.infra_repo_ref}:pull_request",
    "${local.infra_repo_ref}:ref:refs/heads/*",
  ]

  # Apply is reachable two ways, both narrow:
  #   - from the default branch directly
  #   - through a GitHub Environment, whose required-reviewer rule then gates
  #     AWS write access itself
  apply_subjects = concat(
    [for b in var.apply_branches : "${local.infra_repo_ref}:ref:refs/heads/${b}"],
    [for e in var.apply_environments : "${local.infra_repo_ref}:environment:${e}"],
  )

  # Application repositories get image push and nothing else.
  ecr_subjects = flatten([
    for r in var.app_repos : [
      "repo:${var.github_org}/${r}:ref:refs/heads/*",
      "repo:${var.github_org}/${r}:environment:dev",
      "repo:${var.github_org}/${r}:environment:prod",
    ]
  ])

  state_bucket_arn = "arn:aws:s3:::${var.state_bucket}"
  prefix           = var.resource_prefix

  # Names are fixed, so the ARNs are derivable. Building them here rather than
  # reading them back off the resources keeps the policy documents free of
  # plan-time unknowns: `terraform plan` then shows the real IAM policy diff in
  # a pull request instead of "(known after apply)", which is the difference
  # between a reviewable IAM change and an unreviewable one.
  role_name_plan  = "${var.resource_prefix}-gha-tf-plan"
  role_name_apply = "${var.resource_prefix}-gha-tf-apply"
  role_name_ecr   = "${var.resource_prefix}-gha-ecr-push"
  boundary_name   = "${var.resource_prefix}-workload-boundary"

  platform_boundary_name = "${var.resource_prefix}-platform-boundary"
  platform_boundary_arn  = "arn:aws:iam::${local.account_id}:policy/${local.platform_boundary_name}"

  role_arn_plan  = "arn:aws:iam::${local.account_id}:role/${local.role_name_plan}"
  role_arn_apply = "arn:aws:iam::${local.account_id}:role/${local.role_name_apply}"
  role_arn_ecr   = "arn:aws:iam::${local.account_id}:role/${local.role_name_ecr}"
  boundary_arn   = "arn:aws:iam::${local.account_id}:policy/${local.boundary_name}"
}

# Trust policy shared in shape by all three roles: GitHub's OIDC provider, the
# sts.amazonaws.com audience, and an explicit subject allow-list.
data "aws_iam_policy_document" "github_assume_role" {
  for_each = {
    plan  = local.plan_subjects
    apply = local.apply_subjects
    ecr   = local.ecr_subjects
  }

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.github_oidc_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = each.value
    }
  }
}

# Published so environment roots can read the boundary ARN rather than
# hardcoding it. Every module that creates an IAM role needs it, and
# iam:CreateRole is refused without it.
resource "aws_ssm_parameter" "workload_boundary_arn" {
  #checkov:skip=CKV2_AWS_34:An IAM policy ARN is an identifier, not a credential. This root runs before any environment CMK exists, so there is nothing to encrypt with.
  name        = "/jimag/iam/workload-boundary-arn"
  description = "Permissions boundary required on every role created by CI."
  type        = "String"
  value       = aws_iam_policy.workload_boundary.arn
}

resource "aws_ssm_parameter" "ci_apply_role_arn" {
  #checkov:skip=CKV2_AWS_34:An IAM role ARN is an identifier, not a credential. See workload_boundary_arn.
  name        = "/jimag/iam/ci-apply-role-arn"
  description = "CI apply role. Granted cluster-admin and KMS key administration."
  type        = "String"
  value       = local.role_arn_apply
}
