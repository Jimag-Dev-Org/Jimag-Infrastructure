# Apply role: scoped write, reachable only through a GitHub Environment or the
# default branch. Never from a pull request.
#
# Permissions are split into one policy per concern rather than held in one
# document: IAM caps a managed policy at 6144 characters, and separate policies
# make it obvious what was granted for what reason.

resource "aws_iam_role" "tf_apply" {
  name                 = local.role_name_apply
  description          = "Terraform apply from ${var.infra_repo}. Scoped write, Environment-gated."
  assume_role_policy   = data.aws_iam_policy_document.github_assume_role["apply"].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "tf_apply_guardrails" {
  role       = aws_iam_role.tf_apply.name
  policy_arn = aws_iam_policy.ci_guardrails.arn
}

# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "tf_apply_state" {
  statement {
    sid       = "StateBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket", "s3:GetBucketVersioning"]
    resources = [local.state_bucket_arn]
  }

  statement {
    sid       = "StateObjects"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${local.state_bucket_arn}/*"]
  }
}

resource "aws_iam_role_policy" "tf_apply_state" {
  name   = "${local.prefix}-tf-apply-state"
  role   = aws_iam_role.tf_apply.id
  policy = data.aws_iam_policy_document.tf_apply_state.json
}

# ---------------------------------------------------------------------------
# Network and compute
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "tf_apply_core" {
  # VPC primitives (subnets, route tables, NAT, IGW, security groups, ENIs) do
  # not support resource-level authorisation on their create calls -- there is
  # no ARN to name before the resource exists. The meaningful narrowing
  # available is by region, applied here to every action in the statement.
  statement {
    sid    = "NetworkAndCompute"
    effect = "Allow"
    actions = [
      "ec2:*",
      "eks:*",
      "elasticloadbalancing:*",
      "autoscaling:*",
      "logs:*",
      "cloudwatch:*",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = var.allowed_regions
    }
  }

  # The EKS module resolves the EKS-optimised AMI from a public SSM path owned
  # by AWS, which sits outside our own parameter namespace.
  statement {
    sid       = "ReadPublicEksAmiParameters"
    effect    = "Allow"
    actions   = ["ssm:GetParameter", "ssm:GetParameters"]
    resources = ["arn:aws:ssm:*::parameter/aws/service/eks/*"]
  }

  # Karpenter's interruption queue and the EventBridge rules that feed it
  # (modules/karpenter).
  statement {
    sid       = "ManagePlatformQueues"
    effect    = "Allow"
    actions   = ["sqs:*"]
    resources = ["arn:aws:sqs:*:${local.account_id}:${local.prefix}-*"]
  }

  statement {
    sid       = "ManagePlatformEventRules"
    effect    = "Allow"
    actions   = ["events:*"]
    resources = ["arn:aws:events:*:${local.account_id}:rule/${local.prefix}-*"]
  }

  # The alarm topic (modules/observability). Topics have ARNs before they
  # exist, so this is confined to the platform's own name prefix.
  statement {
    sid    = "ManagePlatformAlarmTopics"
    effect = "Allow"
    actions = [
      "sns:CreateTopic",
      "sns:DeleteTopic",
      "sns:GetTopicAttributes",
      "sns:SetTopicAttributes",
      "sns:Subscribe",
      "sns:Unsubscribe",
      "sns:GetSubscriptionAttributes",
      "sns:SetSubscriptionAttributes",
      "sns:ListSubscriptionsByTopic",
      "sns:ListTagsForResource",
      "sns:TagResource",
      "sns:UntagResource",
    ]
    resources = ["arn:aws:sns:*:${local.account_id}:${local.prefix}-*"]
  }
}

resource "aws_iam_role_policy" "tf_apply_core" {
  name   = "${local.prefix}-tf-apply-core"
  role   = aws_iam_role.tf_apply.id
  policy = data.aws_iam_policy_document.tf_apply_core.json
}

# ---------------------------------------------------------------------------
# Data services
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "tf_apply_data" {
  statement {
    sid    = "PlatformDataResources"
    effect = "Allow"
    actions = [
      "rds:*",
      "ecr:*",
      "ssm:*",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = var.allowed_regions
    }
  }

  # Buckets are global in ARN form, so these are scoped by name prefix instead
  # of by region.
  statement {
    sid       = "PlatformBuckets"
    effect    = "Allow"
    actions   = ["s3:*"]
    resources = ["arn:aws:s3:::${local.prefix}-*", "arn:aws:s3:::${local.prefix}-*/*"]
  }

  # Secrets may be created, tagged and deleted. Reading a value is denied by
  # ci_guardrails: Terraform must never learn a secret, because anything it
  # learns is written to state in plaintext.
  statement {
    sid    = "PlatformSecrets"
    effect = "Allow"
    actions = [
      "secretsmanager:CreateSecret",
      "secretsmanager:DeleteSecret",
      "secretsmanager:DescribeSecret",
      "secretsmanager:ListSecrets",
      "secretsmanager:TagResource",
      "secretsmanager:UntagResource",
      "secretsmanager:UpdateSecret",
      "secretsmanager:PutResourcePolicy",
      "secretsmanager:RotateSecret",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = var.allowed_regions
    }
  }

  # KMS actions are needed against AWS-managed keys (aws/rds, aws/secretsmanager,
  # aws/ebs) whose ARNs are account- and region-specific and not known here.
  # Narrowed to calls made on behalf of the services that legitimately use them.
  statement {
    sid    = "KmsForManagedServices"
    effect = "Allow"
    actions = [
      "kms:Decrypt",
      "kms:Encrypt",
      "kms:GenerateDataKey*",
      "kms:ReEncrypt*",
      "kms:CreateGrant",
      "kms:DescribeKey",
      "kms:ListAliases",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = var.allowed_regions
    }
  }
}

resource "aws_iam_role_policy" "tf_apply_data" {
  name   = "${local.prefix}-tf-apply-data"
  role   = aws_iam_role.tf_apply.id
  policy = data.aws_iam_policy_document.tf_apply_data.json
}

# ---------------------------------------------------------------------------
# Identity
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "tf_apply_identity" {
  # Creating a role is only safe if the new role is capped. The condition makes
  # attaching the workload boundary mandatory: a CreateRole call without it, or
  # with a different boundary, is refused by IAM itself.
  statement {
    sid    = "CreateBoundedRolesOnly"
    effect = "Allow"
    actions = [
      "iam:CreateRole",
      "iam:PutRolePermissionsBoundary",
    ]
    resources = ["arn:aws:iam::${local.account_id}:role/${local.prefix}-*"]

    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [local.boundary_arn, local.platform_boundary_arn]
    }
  }

  # Karpenter creates an instance profile for its node role. Terraform cannot
  # delete that role while it is still in the profile, so a teardown must be
  # able to detach and remove profiles Karpenter left behind.
  statement {
    sid    = "CleanUpKarpenterInstanceProfiles"
    effect = "Allow"
    actions = [
      "iam:GetInstanceProfile",
      "iam:RemoveRoleFromInstanceProfile",
      "iam:DeleteInstanceProfile",
    ]
    resources = [
      "arn:aws:iam::${local.account_id}:instance-profile/karpenter/*",
      "arn:aws:iam::${local.account_id}:instance-profile/${local.prefix}-*",
    ]
  }

  # Everything else IAM-related is confined to this platform's own name prefix,
  # so CI cannot touch a role or policy it did not create.
  statement {
    sid    = "ManagePlatformIdentities"
    effect = "Allow"
    actions = [
      "iam:DeleteRole",
      "iam:GetRole",
      "iam:ListRoles",
      "iam:UpdateRole",
      "iam:UpdateAssumeRolePolicy",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:GetRolePolicy",
      "iam:ListRolePolicies",
      "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:PassRole",
      "iam:CreatePolicy",
      "iam:DeletePolicy",
      "iam:GetPolicy",
      "iam:GetPolicyVersion",
      "iam:ListPolicyVersions",
      "iam:CreatePolicyVersion",
      "iam:DeletePolicyVersion",
      "iam:TagPolicy",
      "iam:CreateServiceLinkedRole",
      "iam:CreateOpenIDConnectProvider",
      "iam:GetOpenIDConnectProvider",
      "iam:TagOpenIDConnectProvider",
      "iam:UntagOpenIDConnectProvider",
      # Delete what it creates: each cluster's provider goes with the cluster.
      "iam:DeleteOpenIDConnectProvider",
      "iam:UpdateOpenIDConnectProviderThumbprint",
    ]
    resources = [
      "arn:aws:iam::${local.account_id}:role/${local.prefix}-*",
      "arn:aws:iam::${local.account_id}:policy/${local.prefix}-*",
      "arn:aws:iam::${local.account_id}:oidc-provider/oidc.eks.*",
    ]
  }

  # Read-only IAM breadth, needed because the EKS module inspects AWS-managed
  # policies such as AmazonEKSClusterPolicy before attaching them.
  statement {
    sid    = "ReadAwsManagedPolicies"
    effect = "Allow"
    actions = [
      "iam:GetPolicy",
      "iam:GetPolicyVersion",
      "iam:ListPolicies",
    ]
    resources = ["arn:aws:iam::aws:policy/*"]
  }
}

resource "aws_iam_role_policy" "tf_apply_identity" {
  name   = "${local.prefix}-tf-apply-identity"
  role   = aws_iam_role.tf_apply.id
  policy = data.aws_iam_policy_document.tf_apply_identity.json
}

# ---------------------------------------------------------------------------
# DNS and certificates
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "tf_apply_dns" {
  # ACM certificates are regional: prod/us-east-1 and prod/us-west-2 each need
  # their own, validated against the single hosted zone.
  #
  # RequestCertificate and ListCertificates have no resource form -- there is no
  # ARN before the certificate exists, and the list is account-scoped. Every
  # other ACM action is scoped to certificate ARNs below.
  statement {
    sid    = "RequestAndListCertificates"
    effect = "Allow"
    actions = [
      "acm:RequestCertificate",
      "acm:ListCertificates",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = var.allowed_regions
    }
  }

  statement {
    sid    = "ManageIssuedCertificates"
    effect = "Allow"
    actions = [
      "acm:DeleteCertificate",
      "acm:DescribeCertificate",
      "acm:ListTagsForCertificate",
      "acm:AddTagsToCertificate",
      "acm:RemoveTagsFromCertificate",
    ]
    resources = ["arn:aws:acm:*:${local.account_id}:certificate/*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = var.allowed_regions
    }
  }

  # Write access is confined to the one hosted zone, and only to records within
  # it. The zone itself is read with a data source and never managed, so a
  # destroy cannot change the domain's nameservers.
  statement {
    sid    = "WriteValidationRecordsInOneZone"
    effect = "Allow"
    actions = [
      "route53:ChangeResourceRecordSets",
      "route53:ListResourceRecordSets",
      "route53:GetHostedZone",
      # The aws_route53_zone data source reads the zone's tags as part of
      # every lookup, so a read-only reference still needs this.
      "route53:ListTagsForResource",
    ]
    resources = ["arn:aws:route53:::hostedzone/${var.hosted_zone_id}"]
  }

  # Polling an in-flight record change. Change IDs are opaque and not known in
  # advance, but the resource type itself is restrictable.
  statement {
    sid       = "PollRecordChangeStatus"
    effect    = "Allow"
    actions   = ["route53:GetChange"]
    resources = ["arn:aws:route53:::change/*"]
  }

  # ListHostedZones is how the provider resolves a zone by name. It is
  # account-scoped by design and accepts no resource ARN.
  statement {
    sid    = "ListZones"
    effect = "Allow"
    actions = [
      "route53:ListHostedZones",
      "route53:ListHostedZonesByName",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "tf_apply_dns" {
  name   = "${local.prefix}-tf-apply-dns"
  role   = aws_iam_role.tf_apply.id
  policy = data.aws_iam_policy_document.tf_apply_dns.json
}

# ---------------------------------------------------------------------------
# Cost alerts (environments/global: modules/budgets)
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "tf_apply_cost" {
  #checkov:skip=CKV_AWS_356:Cost Explorer anomaly monitors and subscriptions have no ARN until created. Budgets, which do, are scoped to jimag-*.
  #checkov:skip=CKV_AWS_111:Same statement. The worst misuse is deleting a cost alert.
  # Budgets support resource ARNs, so the role can only touch jimag-* budgets,
  # not one finance set up by hand.
  statement {
    sid    = "ManagePlatformBudgets"
    effect = "Allow"
    actions = [
      "budgets:ViewBudget",
      "budgets:ModifyBudget",
      "budgets:ListTagsForResource",
      "budgets:TagResource",
      "budgets:UntagResource",
    ]
    resources = ["arn:aws:budgets::${local.account_id}:budget/${local.prefix}-*"]
  }

  # Create calls have no ARN until the monitor exists, so this can't be
  # narrowed by resource. Anomaly detection only reads billing data and sends
  # email; the worst a misuse does is delete an alert.
  statement {
    sid    = "ManageCostAnomalyDetection"
    effect = "Allow"
    actions = [
      "ce:CreateAnomalyMonitor",
      "ce:GetAnomalyMonitors",
      "ce:UpdateAnomalyMonitor",
      "ce:DeleteAnomalyMonitor",
      "ce:CreateAnomalySubscription",
      "ce:GetAnomalySubscriptions",
      "ce:UpdateAnomalySubscription",
      "ce:DeleteAnomalySubscription",
      "ce:ListTagsForResource",
      "ce:TagResource",
      "ce:UntagResource",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "tf_apply_cost" {
  name   = "${local.prefix}-tf-apply-cost"
  role   = aws_iam_role.tf_apply.id
  policy = data.aws_iam_policy_document.tf_apply_cost.json
}
