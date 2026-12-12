# IRSA roles and EKS access entries. Every role carries the permissions
# boundary from ADR 0001.

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region

  # Condition keys use the issuer host and path, not the full URL. Accept
  # either form so a caller can't break the trust policy with the wrong one.
  oidc_host = replace(var.oidc_issuer_url, "https://", "")
}

# IRSA trust policy per namespace/serviceaccount pair.
#
# The sub condition binds the role to one ServiceAccount; without it any pod in
# the cluster could assume it. The aud condition stops the role trusting tokens
# minted for another audience.
data "aws_iam_policy_document" "irsa_assume" {
  for_each = {
    external_secrets = { namespace = "external-secrets", service_account = "external-secrets" }
    inventory_svc    = { namespace = "dev", service_account = "inventory-svc" }
    fluent_bit       = { namespace = "logging", service_account = "fluent-bit" }
    alb_controller   = { namespace = "kube-system", service_account = "aws-load-balancer-controller" }
  }

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [var.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["system:serviceaccount:${each.value.namespace}:${each.value.service_account}"]
    }
  }
}

# ---------------------------------------------------------------------------
# External Secrets
# ---------------------------------------------------------------------------

resource "aws_iam_role" "external_secrets" {
  name                 = "${var.name_prefix}-external-secrets"
  description          = "Reads the RDS-managed credential and published SSM parameters."
  assume_role_policy   = data.aws_iam_policy_document.irsa_assume["external_secrets"].json
  permissions_boundary = var.permissions_boundary_arn
}

data "aws_iam_policy_document" "external_secrets" {
  #checkov:skip=CKV_AWS_356:secretsmanager:ListSecrets accepts no resource ARN. It returns metadata only, never a value, and the read that follows is conditioned on the database instance tag.
  # RDS names its secret rds!db-<resource-id>, which isn't predictable, so the
  # instance ARN tag is what narrows this to one database.
  statement {
    sid    = "ReadRdsManagedCredential"
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret",
    ]
    resources = ["arn:aws:secretsmanager:${local.region}:${local.account_id}:secret:rds!*"]

    condition {
      test     = "StringEquals"
      variable = "secretsmanager:ResourceTag/aws:rds:primaryDBInstanceArn"
      values   = [var.db_instance_arn]
    }
  }

  # How the tag filter resolves a name. Metadata only, and takes no ARN.
  statement {
    sid       = "DiscoverSecretsByTag"
    effect    = "Allow"
    actions   = ["secretsmanager:ListSecrets"]
    resources = ["*"]
  }

  statement {
    sid    = "ReadPublishedParameters"
    effect = "Allow"
    actions = [
      "ssm:GetParameter",
      "ssm:GetParameters",
      "ssm:GetParametersByPath",
    ]
    resources = ["arn:aws:ssm:${local.region}:${local.account_id}:parameter${var.ssm_parameter_prefix}/*"]
  }

  # ViaService confines this to decryption performed by SSM for this role.
  statement {
    sid       = "DecryptViaSsm"
    effect    = "Allow"
    actions   = ["kms:Decrypt"]
    resources = [var.kms_key_arn]

    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["ssm.${local.region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "external_secrets" {
  name   = "${var.name_prefix}-external-secrets"
  role   = aws_iam_role.external_secrets.id
  policy = data.aws_iam_policy_document.external_secrets.json
}

# ---------------------------------------------------------------------------
# Inventory service
# ---------------------------------------------------------------------------

resource "aws_iam_role" "inventory_svc" {
  name                 = "${var.name_prefix}-inventory-svc"
  description          = "Car image object access for the inventory service."
  assume_role_policy   = data.aws_iam_policy_document.irsa_assume["inventory_svc"].json
  permissions_boundary = var.permissions_boundary_arn
}

data "aws_iam_policy_document" "inventory_svc" {
  # Object-level only. The ARN comes from the data layer's output rather than
  # being rebuilt from a literal.
  statement {
    sid    = "ObjectAccess"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:AbortMultipartUpload",
    ]
    resources = ["${var.images_bucket_arn}/*"]
  }

  statement {
    sid       = "ListBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [var.images_bucket_arn]
  }

  # Objects are KMS encrypted.
  statement {
    sid       = "UseBucketKey"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [var.kms_key_arn]

    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["s3.${local.region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "inventory_svc" {
  name   = "${var.name_prefix}-inventory-svc"
  role   = aws_iam_role.inventory_svc.id
  policy = data.aws_iam_policy_document.inventory_svc.json
}

# ---------------------------------------------------------------------------
# Fluent Bit
# ---------------------------------------------------------------------------

resource "aws_iam_role" "fluent_bit" {
  name                 = "${var.name_prefix}-fluent-bit"
  description          = "Ships container logs to CloudWatch."
  assume_role_policy   = data.aws_iam_policy_document.irsa_assume["fluent_bit"].json
  permissions_boundary = var.permissions_boundary_arn
}

data "aws_iam_policy_document" "fluent_bit" {
  # Write only, and only to this environment's group. No CreateLogGroup: the
  # group is created by Terraform with retention and encryption already set, and
  # a shipper that can create groups will quietly make unencrypted ones.
  statement {
    sid    = "WriteWorkloadLogs"
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogStreams",
    ]
    resources = ["${var.workload_log_group_arn}:*"]
  }

  statement {
    sid       = "DescribeGroups"
    effect    = "Allow"
    actions   = ["logs:DescribeLogGroups"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "fluent_bit" {
  name   = "${var.name_prefix}-fluent-bit"
  role   = aws_iam_role.fluent_bit.id
  policy = data.aws_iam_policy_document.fluent_bit.json
}

# ---------------------------------------------------------------------------
# AWS Load Balancer Controller — production only
# ---------------------------------------------------------------------------

resource "aws_iam_role" "alb_controller" {
  count = var.enable_alb_controller ? 1 : 0

  name                 = "${var.name_prefix}-alb-controller"
  description          = "AWS Load Balancer Controller. Creates and manages ALBs from Ingress resources."
  assume_role_policy   = data.aws_iam_policy_document.irsa_assume["alb_controller"].json
  permissions_boundary = var.permissions_boundary_arn
}

data "aws_iam_policy_document" "alb_controller" {
  #checkov:skip=CKV_AWS_356:Describe* cannot be resource-scoped; the controller enumerates subnets, security groups and target groups before their ARNs exist. Every mutating statement is confined by aws:RequestedRegion.
  #checkov:skip=CKV_AWS_111:Same statement. Load balancer and target group creation has no ARN to name in advance.
  #checkov:skip=CKV_AWS_109:iam:CreateServiceLinkedRole is conditioned on iam:AWSServiceName = elasticloadbalancing.amazonaws.com, so it can create exactly one role.
  count = var.enable_alb_controller ? 1 : 0

  # Discovery happens before the controller knows any ARNs.
  statement {
    sid    = "Discovery"
    effect = "Allow"
    actions = [
      "ec2:DescribeAccountAttributes",
      "ec2:DescribeAddresses",
      "ec2:DescribeAvailabilityZones",
      "ec2:DescribeInternetGateways",
      "ec2:DescribeVpcs",
      "ec2:DescribeSubnets",
      "ec2:DescribeSecurityGroups",
      "ec2:DescribeInstances",
      "ec2:DescribeNetworkInterfaces",
      "ec2:DescribeTags",
      "elasticloadbalancing:Describe*",
      "acm:ListCertificates",
      "acm:DescribeCertificate",
      "iam:ListServerCertificates",
      "iam:GetServerCertificate",
      "cognito-idp:DescribeUserPoolClient",
      "waf-regional:GetWebACL",
      "wafv2:GetWebACL",
      "shield:GetSubscriptionState",
    ]
    resources = ["*"]
  }

  # Managing load balancers and target groups. Confined to this region.
  statement {
    sid    = "ManageLoadBalancers"
    effect = "Allow"
    actions = [
      "elasticloadbalancing:CreateLoadBalancer",
      "elasticloadbalancing:DeleteLoadBalancer",
      "elasticloadbalancing:ModifyLoadBalancerAttributes",
      "elasticloadbalancing:SetIpAddressType",
      "elasticloadbalancing:SetSecurityGroups",
      "elasticloadbalancing:SetSubnets",
      "elasticloadbalancing:CreateListener",
      "elasticloadbalancing:DeleteListener",
      "elasticloadbalancing:ModifyListener",
      "elasticloadbalancing:CreateRule",
      "elasticloadbalancing:DeleteRule",
      "elasticloadbalancing:ModifyRule",
      "elasticloadbalancing:SetRulePriorities",
      "elasticloadbalancing:CreateTargetGroup",
      "elasticloadbalancing:DeleteTargetGroup",
      "elasticloadbalancing:ModifyTargetGroup",
      "elasticloadbalancing:ModifyTargetGroupAttributes",
      "elasticloadbalancing:RegisterTargets",
      "elasticloadbalancing:DeregisterTargets",
      "elasticloadbalancing:AddTags",
      "elasticloadbalancing:RemoveTags",
      "elasticloadbalancing:AddListenerCertificates",
      "elasticloadbalancing:RemoveListenerCertificates",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [local.region]
    }
  }

  # The controller manages a security group for the load balancer it creates.
  statement {
    sid    = "ManageLoadBalancerSecurityGroups"
    effect = "Allow"
    actions = [
      "ec2:CreateSecurityGroup",
      "ec2:DeleteSecurityGroup",
      "ec2:AuthorizeSecurityGroupIngress",
      "ec2:RevokeSecurityGroupIngress",
      "ec2:CreateTags",
      "ec2:DeleteTags",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [local.region]
    }
  }

  statement {
    sid       = "CreateServiceLinkedRole"
    effect    = "Allow"
    actions   = ["iam:CreateServiceLinkedRole"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "iam:AWSServiceName"
      values   = ["elasticloadbalancing.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "alb_controller" {
  count = var.enable_alb_controller ? 1 : 0

  name   = "${var.name_prefix}-alb-controller"
  role   = aws_iam_role.alb_controller[0].id
  policy = data.aws_iam_policy_document.alb_controller[0].json
}

# ---------------------------------------------------------------------------
# EKS access entries
# ---------------------------------------------------------------------------

# Access entries replaced the aws-auth ConfigMap: real API objects, so cluster
# access is an auditable resource rather than an in-cluster edit.
resource "aws_eks_access_entry" "cluster_admin" {
  for_each = toset(var.cluster_admin_principal_arns)

  cluster_name  = var.cluster_name
  principal_arn = each.value
  type          = "STANDARD"
}

resource "aws_eks_access_policy_association" "cluster_admin" {
  for_each = toset(var.cluster_admin_principal_arns)

  cluster_name  = var.cluster_name
  principal_arn = aws_eks_access_entry.cluster_admin[each.value].principal_arn
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  access_scope {
    type = "cluster"
  }
}
