# Permissions boundary for the roles that run the platform itself: the EKS
# cluster role, the node role, and the Karpenter controller and node roles.
#
# The workload boundary is sized for application pods (S3, secrets, logs). Under
# it the VPC CNI on each node cannot attach network interfaces, so nodes never
# become Ready, and Karpenter cannot launch an instance. These roles need
# compute and networking. What they still must never do is change IAM, other
# than the instance profiles Karpenter manages for its own nodes.

data "aws_iam_policy_document" "platform_boundary" {
  #checkov:skip=CKV_AWS_356:A boundary is a ceiling, not a grant. The attached policies (AWS-managed EKS policies, the Karpenter controller policy) narrow it per role.
  #checkov:skip=CKV_AWS_111:Same: write access here only caps what the role's own policies may grant.
  statement {
    sid    = "ComputeAndNetworking"
    effect = "Allow"
    actions = [
      "ec2:*",
      "eks:*",
      # A separate service from eks:*. The Pod Identity agent calls it with the
      # node role to fetch credentials for pods; without it every Pod Identity
      # association fails with AccessDenied.
      "eks-auth:AssumeRoleForPodIdentity",
      "elasticloadbalancing:*",
      "autoscaling:*",
      "ecr:GetAuthorizationToken",
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
      "ecr:DescribeRepositories",
      "ecr:ListImages",
      "ssm:GetParameter",
      "ssm:GetParameters",
      "ssm:DescribeInstanceInformation",
      "ssm:UpdateInstanceInformation",
      "ssm:ListAssociations",
      "ssm:ListInstanceAssociations",
      "ssm:GetDocument",
      "ssm:DescribeDocument",
      "ssmmessages:*",
      "ec2messages:*",
      "logs:*",
      "cloudwatch:PutMetricData",
      "kms:Decrypt",
      "kms:Encrypt",
      "kms:GenerateDataKey*",
      "kms:ReEncrypt*",
      "kms:DescribeKey",
      "kms:CreateGrant",
      "kms:ListGrants",
      "pricing:GetProducts",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = var.allowed_regions
    }
  }

  # Karpenter's interruption queue.
  statement {
    sid       = "PlatformQueues"
    effect    = "Allow"
    actions   = ["sqs:*"]
    resources = ["arn:aws:sqs:*:${local.account_id}:${var.resource_prefix}-*"]
  }

  # Karpenter creates an instance profile per EC2NodeClass (named after the
  # cluster) and passes the node role to EC2. Both confined to this platform.
  statement {
    sid    = "KarpenterInstanceProfiles"
    effect = "Allow"
    actions = [
      "iam:CreateInstanceProfile",
      "iam:DeleteInstanceProfile",
      "iam:GetInstanceProfile",
      "iam:TagInstanceProfile",
      "iam:AddRoleToInstanceProfile",
      "iam:RemoveRoleFromInstanceProfile",
      "iam:ListInstanceProfiles",
    ]
    # Karpenter 1.x creates profiles under a path:
    # instance-profile/karpenter/<region>/<cluster>/<nodeclass-uid>/<cluster>_<hash>
    resources = [
      "arn:aws:iam::${local.account_id}:instance-profile/${var.resource_prefix}-*",
      "arn:aws:iam::${local.account_id}:instance-profile/karpenter/*",
    ]
  }

  statement {
    sid       = "PassPlatformRolesOnly"
    effect    = "Allow"
    actions   = ["iam:PassRole", "iam:GetRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/${var.resource_prefix}-*"]
  }

  # The part that matters: no role, policy, user or key creation, and no
  # attaching or editing policies, whatever the role's own policy says.
  statement {
    sid    = "DenyIamMutationExceptInstanceProfiles"
    effect = "Deny"
    actions = [
      "iam:CreateRole",
      "iam:CreateUser",
      "iam:CreatePolicy",
      "iam:CreatePolicyVersion",
      "iam:CreateAccessKey",
      "iam:CreateLoginProfile",
      "iam:DeleteRole",
      "iam:DeleteRolePermissionsBoundary",
      "iam:Attach*",
      "iam:Detach*",
      "iam:Put*",
      "iam:Update*",
      "iam:AddUserToGroup",
      "sts:AssumeRole",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "DenyAccountAndOrganisationControl"
    effect = "Deny"
    actions = [
      "organizations:*",
      "account:*",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "platform_boundary" {
  name        = local.platform_boundary_name
  description = "Permissions boundary for EKS cluster, node and Karpenter roles created by CI."
  policy      = data.aws_iam_policy_document.platform_boundary.json
}

resource "aws_ssm_parameter" "platform_boundary_arn" {
  #checkov:skip=CKV2_AWS_34:An IAM policy ARN is an identifier, not a credential. See workload_boundary_arn.
  name        = "/jimag/iam/platform-boundary-arn"
  description = "Permissions boundary for EKS cluster, node and Karpenter roles."
  type        = "String"
  value       = aws_iam_policy.platform_boundary.arn
}
