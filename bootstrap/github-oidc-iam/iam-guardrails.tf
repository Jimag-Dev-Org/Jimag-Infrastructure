# Guardrails attached to every CI role.
#
# A Deny here cannot be overridden by any Allow, in this policy or another, so
# these hold even if a future Allow is written too broadly.

data "aws_iam_policy_document" "ci_guardrails" {
  # IAM users are long-lived credentials. CI has OIDC and never needs one; the
  # only reason to create one is to escape the OIDC trust boundary.
  statement {
    sid    = "DenyIamUserCreation"
    effect = "Deny"
    actions = [
      "iam:CreateUser",
      "iam:UpdateUser",
      "iam:AttachUserPolicy",
      "iam:PutUserPolicy",
      "iam:CreateAccessKey",
      "iam:UpdateAccessKey",
      "iam:CreateLoginProfile",
      "iam:UpdateLoginProfile",
    ]
    resources = ["*"]
  }

  # Nothing in this platform is account- or organisation-level.
  statement {
    sid    = "DenyAccountAndOrganisationControl"
    effect = "Deny"
    actions = [
      "organizations:*",
      "account:*",
    ]
    resources = ["*"]
  }

  # Removing a permissions boundary from a role is privilege escalation by
  # another name.
  statement {
    sid    = "DenyBoundaryRemoval"
    effect = "Deny"
    actions = [
      "iam:DeleteRolePermissionsBoundary",
      "iam:DeleteUserPermissionsBoundary",
    ]
    resources = ["*"]
  }

  # The GitHub OIDC provider is shared by every repository. CI must not be able
  # to delete it or repoint its thumbprint.
  #
  # Scoped to that one ARN. It once denied every OIDC provider, which included
  # each EKS cluster's own provider: Terraform creates that with the cluster
  # and must delete it with the cluster, so the first dev teardown stopped
  # halfway and left the data and network layers running.
  statement {
    sid    = "DenyGitHubOidcProviderTampering"
    effect = "Deny"
    actions = [
      "iam:DeleteOpenIDConnectProvider",
      "iam:UpdateOpenIDConnectProviderThumbprint",
      "iam:RemoveClientIDFromOpenIDConnectProvider",
    ]
    resources = [local.github_oidc_arn]
  }

  # CI must not be able to widen its own trust policy or permissions. These
  # three roles are managed deliberately, not by a pipeline.
  #
  # Writes only. Reading its own role is harmless and required: the EKS module
  # calls iam:GetRole on the current session to grant the cluster creator
  # admin access. An iam:* deny broke that.
  statement {
    sid    = "DenySelfModification"
    effect = "Deny"
    actions = [
      "iam:Create*",
      "iam:Delete*",
      "iam:Update*",
      "iam:Put*",
      "iam:Attach*",
      "iam:Detach*",
      "iam:Tag*",
      "iam:Untag*",
      "iam:Add*",
      "iam:Remove*",
      "iam:PassRole",
    ]
    resources = [
      local.role_arn_plan,
      local.role_arn_apply,
      local.role_arn_ecr,
    ]
  }

  # Terraform never needs to read a secret value: RDS manages its own master
  # password and the cluster reads secrets through External Secrets, not through
  # state. Denying this outright is what keeps a password out of state even if
  # someone later reintroduces a data source that tries to read one.
  statement {
    sid    = "DenySecretValueReads"
    effect = "Deny"
    actions = [
      "secretsmanager:GetSecretValue",
      "secretsmanager:BatchGetSecretValue",
    ]
    resources = ["*"]
  }

  # State is the crown jewel. Objects may be written; the bucket may not be
  # removed and versioning may not be switched off.
  statement {
    sid    = "DenyStateBucketDestruction"
    effect = "Deny"
    actions = [
      "s3:DeleteBucket",
      "s3:PutBucketVersioning",
      "s3:PutBucketPolicy",
    ]
    resources = [local.state_bucket_arn]
  }
}

resource "aws_iam_policy" "ci_guardrails" {
  name        = "${local.prefix}-ci-guardrails"
  description = "Denies that apply to every GitHub Actions role. Cannot be overridden by any Allow."
  policy      = data.aws_iam_policy_document.ci_guardrails.json
}
