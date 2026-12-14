# Karpenter: the controller's identity, the identity it gives the nodes it
# creates, and the queue that tells it a node is about to disappear.
#
# The NodePool and EC2NodeClass that decide *what* to provision are Kubernetes
# resources and live in Jimag-GitOps. This module is only the AWS side.
#
# Karpenter does not replace the managed node group entirely — something has to
# run Karpenter itself, plus CoreDNS. The platform module keeps a small system
# node group; Karpenter handles everything else.

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}
data "aws_partition" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region
  partition  = data.aws_partition.current.partition
  oidc_host  = replace(var.oidc_issuer_url, "https://", "")

  node_role_name     = "${var.name_prefix}-karpenter-node"
  interruption_queue = "${var.name_prefix}-karpenter-interruption"

  # Derived rather than read off the resources. Both names are fixed, and
  # building the ARNs here keeps the controller policy free of plan-time
  # unknowns — so a pull request shows the real IAM diff instead of
  # "(known after apply)".
  node_role_arn          = "arn:${local.partition}:iam::${local.account_id}:role/${local.node_role_name}"
  interruption_queue_arn = "arn:${local.partition}:sqs:${local.region}:${local.account_id}:${local.interruption_queue}"
}

# ---------------------------------------------------------------------------
# The role Karpenter gives to nodes it launches
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "node_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "node" {
  name                 = local.node_role_name
  assume_role_policy   = data.aws_iam_policy_document.node_assume.json
  permissions_boundary = var.permissions_boundary_arn
}

resource "aws_iam_role_policy_attachment" "node" {
  for_each = toset([
    "arn:${local.partition}:iam::aws:policy/AmazonEKSWorkerNodePolicy",
    "arn:${local.partition}:iam::aws:policy/AmazonEKS_CNI_Policy",
    "arn:${local.partition}:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly",
    "arn:${local.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore",
  ])

  role       = aws_iam_role.node.name
  policy_arn = each.value
}

# Nodes authenticate to the cluster through an access entry. Without this they
# launch, boot, and never join — which presents as instances running in EC2 and
# no new nodes in kubectl.
resource "aws_eks_access_entry" "node" {
  cluster_name  = var.cluster_name
  principal_arn = aws_iam_role.node.arn
  type          = "EC2_LINUX"
}

# ---------------------------------------------------------------------------
# Interruption handling
# ---------------------------------------------------------------------------

# Spot reclaims give two minutes' notice. Without this queue Karpenter learns a
# node is gone when it stops responding, and whatever was running on it dies
# with it instead of being drained.
resource "aws_sqs_queue" "interruption" {
  name                      = local.interruption_queue
  message_retention_seconds = 300
  sqs_managed_sse_enabled   = true
}

data "aws_iam_policy_document" "interruption_queue" {
  statement {
    sid    = "AllowEventBridge"
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com", "sqs.amazonaws.com"]
    }
    actions   = ["sqs:SendMessage"]
    resources = [local.interruption_queue_arn]
  }

  statement {
    sid    = "DenyInsecureTransport"
    effect = "Deny"
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    actions   = ["sqs:*"]
    resources = [local.interruption_queue_arn]
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_sqs_queue_policy" "interruption" {
  queue_url = aws_sqs_queue.interruption.url
  policy    = data.aws_iam_policy_document.interruption_queue.json
}

# Four separate event sources, all meaning "this node is about to go away".
resource "aws_cloudwatch_event_rule" "interruption" {
  for_each = {
    spot_interruption = { source = ["aws.ec2"], detail_type = ["EC2 Spot Instance Interruption Warning"] }
    rebalance         = { source = ["aws.ec2"], detail_type = ["EC2 Instance Rebalance Recommendation"] }
    instance_state    = { source = ["aws.ec2"], detail_type = ["EC2 Instance State-change Notification"] }
    scheduled_change  = { source = ["aws.health"], detail_type = ["AWS Health Event"] }
  }

  name        = "${var.name_prefix}-karpenter-${replace(each.key, "_", "-")}"
  description = "Karpenter interruption: ${each.key}"

  event_pattern = jsonencode({
    source        = each.value.source
    "detail-type" = each.value.detail_type
  })
}

resource "aws_cloudwatch_event_target" "interruption" {
  for_each = aws_cloudwatch_event_rule.interruption

  rule      = each.value.name
  target_id = "KarpenterInterruptionQueue"
  arn       = aws_sqs_queue.interruption.arn
}

# ---------------------------------------------------------------------------
# The controller's own identity
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "controller_assume" {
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
      values   = ["system:serviceaccount:${var.namespace}:${var.service_account}"]
    }
  }
}

resource "aws_iam_role" "controller" {
  name                 = "${var.name_prefix}-karpenter-controller"
  assume_role_policy   = data.aws_iam_policy_document.controller_assume.json
  permissions_boundary = var.permissions_boundary_arn
}

data "aws_iam_policy_document" "controller" {
  #checkov:skip=CKV_AWS_356:EC2 Describe*, pricing and instance-type calls accept no resource ARN. Launch and terminate are scoped by the cluster tag below.
  # Launching and inspecting instances. Describe calls take no resource ARN —
  # Karpenter enumerates instance types, AMIs, subnets and prices before it
  # knows what it will launch.
  statement {
    sid    = "Discovery"
    effect = "Allow"
    actions = [
      "ec2:DescribeImages",
      "ec2:DescribeInstances",
      "ec2:DescribeInstanceTypeOfferings",
      "ec2:DescribeInstanceTypes",
      "ec2:DescribeLaunchTemplates",
      "ec2:DescribeSecurityGroups",
      "ec2:DescribeSpotPriceHistory",
      "ec2:DescribeSubnets",
      "ec2:DescribeAvailabilityZones",
      # Karpenter 1.6+ discovers On-Demand Capacity Reservations by default.
      "ec2:DescribeCapacityReservations",
      "pricing:GetProducts",
      "eks:DescribeCluster",
    ]
    resources = ["*"]
  }

  # Creating capacity. Confined to this region.
  statement {
    sid    = "LaunchInstances"
    effect = "Allow"
    actions = [
      "ec2:CreateFleet",
      "ec2:CreateLaunchTemplate",
      "ec2:CreateTags",
      "ec2:RunInstances",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = [local.region]
    }
  }

  # Terminating is scoped by tag: Karpenter may only delete instances and
  # launch templates it created for THIS cluster. Without this condition the
  # controller could terminate any instance in the account.
  statement {
    sid    = "TerminateOwnResources"
    effect = "Allow"
    actions = [
      "ec2:TerminateInstances",
      "ec2:DeleteLaunchTemplate",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "ec2:ResourceTag/kubernetes.io/cluster/${var.cluster_name}"
      values   = ["owned"]
    }
  }

  # Karpenter hands the node role to the instances it launches. Scoped to that
  # one role: PassRole on a wildcard is how a controller becomes an
  # administrator.
  statement {
    sid       = "PassNodeRole"
    effect    = "Allow"
    actions   = ["iam:PassRole"]
    resources = [local.node_role_arn]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ec2.amazonaws.com"]
    }
  }

  statement {
    sid    = "ManageInstanceProfiles"
    effect = "Allow"
    actions = [
      "iam:CreateInstanceProfile",
      "iam:DeleteInstanceProfile",
      "iam:GetInstanceProfile",
      "iam:TagInstanceProfile",
      "iam:AddRoleToInstanceProfile",
      "iam:RemoveRoleFromInstanceProfile",
      # Garbage collection of profiles for deleted node classes.
      "iam:ListInstanceProfiles",
    ]
    resources = ["arn:${local.partition}:iam::${local.account_id}:instance-profile/*"]
  }

  # Reading the EKS-optimised AMI, published by AWS outside our namespace.
  statement {
    sid       = "ReadEksAmiParameters"
    effect    = "Allow"
    actions   = ["ssm:GetParameter"]
    resources = ["arn:${local.partition}:ssm:${local.region}::parameter/aws/service/*"]
  }

  statement {
    sid    = "ConsumeInterruptionQueue"
    effect = "Allow"
    actions = [
      "sqs:DeleteMessage",
      "sqs:GetQueueUrl",
      "sqs:ReceiveMessage",
    ]
    resources = [local.interruption_queue_arn]
  }
}

resource "aws_iam_role_policy" "controller" {
  name   = "${var.name_prefix}-karpenter-controller"
  role   = aws_iam_role.controller.id
  policy = data.aws_iam_policy_document.controller.json
}
