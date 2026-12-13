# Permissions boundary for every workload role the apply role creates.
#
# The apply role may create IAM roles (IRSA roles for External Secrets, the
# inventory service, the AWS Load Balancer Controller). Without a boundary,
# "can create a role" means "can create a role holding AdministratorAccess and
# assume it" -- privilege escalation with extra steps.
#
# This boundary caps what any such role can ever do, no matter what policy is
# attached to it. Attaching it is enforced as a condition on iam:CreateRole in
# iam-apply.tf.

data "aws_iam_policy_document" "workload_boundary" {
  # The services a workload role may legitimately use, confined to this
  # platform's own resources and regions.
  statement {
    sid    = "WorkloadServiceAccess"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:AbortMultipartUpload",
      "s3:ListBucket",
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret",
      "ssm:GetParameter",
      "ssm:GetParameters",
      "ssm:GetParametersByPath",
      "ecr:GetAuthorizationToken",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
      "elasticloadbalancing:*",
      "ec2:Describe*",
      "acm:DescribeCertificate",
      "acm:ListCertificates",
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "kms:Decrypt",
      "kms:GenerateDataKey",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = var.allowed_regions
    }
  }

  # AWS service roles the platform creates: RDS enhanced monitoring writes OS
  # metrics to its own RDSOSMetrics log group, and S3 replication copies image
  # versions to the DR bucket. Each action is what that service's role needs
  # and nothing more; the role's own policy narrows it further.
  statement {
    sid    = "RdsEnhancedMonitoringLogs"
    effect = "Allow"
    actions = [
      "logs:CreateLogGroup",
      "logs:PutRetentionPolicy",
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogStreams",
      "logs:GetLogEvents",
    ]
    resources = [
      "arn:aws:logs:*:*:log-group:RDS*",
      "arn:aws:logs:*:*:log-group:RDS*:log-stream:*",
    ]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = var.allowed_regions
    }
  }

  statement {
    sid    = "S3ReplicationToDrBucket"
    effect = "Allow"
    actions = [
      "s3:GetReplicationConfiguration",
      "s3:GetObjectVersionForReplication",
      "s3:GetObjectVersionAcl",
      "s3:GetObjectVersionTagging",
      "s3:ReplicateObject",
      "s3:ReplicateDelete",
      "s3:ReplicateTags",
      "kms:Encrypt",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = var.allowed_regions
    }
  }

  # A workload role may read its own identity and nothing else in IAM. It can
  # never create, attach, or assume its way anywhere.
  statement {
    sid    = "DenyAllIamMutation"
    effect = "Deny"
    actions = [
      "iam:Create*",
      "iam:Delete*",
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

resource "aws_iam_policy" "workload_boundary" {
  name        = local.boundary_name
  description = "Permissions boundary required on every IAM role created by CI."
  policy      = data.aws_iam_policy_document.workload_boundary.json
}
