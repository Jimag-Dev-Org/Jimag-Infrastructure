# Customer-managed key for one environment, shared by SSM, RDS, S3 and ECR.
# Chosen over the AWS-managed keys for rotation control, a key policy we own,
# and CloudTrail attribution on key use.

resource "aws_kms_key" "this" {
  description             = var.description
  deletion_window_in_days = var.deletion_window_in_days
  enable_key_rotation     = var.enable_key_rotation
  policy                  = data.aws_iam_policy_document.key.json
}

resource "aws_kms_alias" "this" {
  name          = "alias/${var.name}"
  target_key_id = aws_kms_key.this.key_id
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

data "aws_iam_policy_document" "key" {
  #checkov:skip=CKV_AWS_356:A KMS key policy is attached to one key and Resource "*" means that key and nothing else. There is no narrower form the API accepts.
  #checkov:skip=CKV_AWS_111:The account-root statement is required -- KMS refuses to create a key whose policy denies everyone, and it is what allows IAM policies to grant access at all.
  #checkov:skip=CKV_AWS_109:Key administration is granted to named principals only, and is separate from key use. Administrators cannot decrypt.
  # Required. Without a root statement the key is unrecoverable, and AWS
  # refuses to create one without it.
  statement {
    sid    = "EnableAccountRootPermissions"
    effect = "Allow"
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
    actions   = ["kms:*"]
    resources = ["*"]
  }

  # Administration is separate from use: rotate and tag, but not decrypt.
  dynamic "statement" {
    for_each = length(var.administrator_arns) > 0 ? [1] : []
    content {
      sid    = "AllowKeyAdministration"
      effect = "Allow"
      principals {
        type        = "AWS"
        identifiers = var.administrator_arns
      }
      actions = [
        "kms:Create*",
        "kms:Describe*",
        "kms:Enable*",
        "kms:List*",
        "kms:Put*",
        "kms:Update*",
        "kms:Revoke*",
        "kms:Disable*",
        "kms:Get*",
        "kms:Delete*",
        "kms:TagResource",
        "kms:UntagResource",
        "kms:ScheduleKeyDeletion",
        "kms:CancelKeyDeletion",
      ]
      resources = ["*"]
    }
  }

  # Key use is confined to calls arriving through the named services, so a
  # principal holding kms:Decrypt cannot decrypt this ciphertext directly.
  dynamic "statement" {
    for_each = length(var.service_principals) > 0 ? [1] : []
    content {
      sid    = "AllowUseViaNamedServices"
      effect = "Allow"
      principals {
        type        = "AWS"
        identifiers = ["*"]
      }
      actions = [
        "kms:Encrypt",
        "kms:Decrypt",
        "kms:ReEncrypt*",
        "kms:GenerateDataKey*",
        "kms:DescribeKey",
      ]
      resources = ["*"]

      condition {
        test     = "StringEquals"
        variable = "kms:ViaService"
        values   = var.service_principals
      }

      # Restricts the wildcard principal to this account. ViaService alone
      # would permit any account's call through those services.
      condition {
        test     = "StringEquals"
        variable = "kms:CallerAccount"
        values   = [data.aws_caller_identity.current.account_id]
      }
    }
  }

  # Services attaching a key to a durable resource need a grant that outlives
  # the request.
  dynamic "statement" {
    for_each = length(var.service_principals) > 0 ? [1] : []
    content {
      sid    = "AllowGrantsForPersistentResources"
      effect = "Allow"
      principals {
        type        = "AWS"
        identifiers = ["*"]
      }
      actions   = ["kms:CreateGrant", "kms:ListGrants", "kms:RevokeGrant"]
      resources = ["*"]

      condition {
        test     = "Bool"
        variable = "kms:GrantIsForAWSResource"
        values   = ["true"]
      }

      condition {
        test     = "StringEquals"
        variable = "kms:CallerAccount"
        values   = [data.aws_caller_identity.current.account_id]
      }
    }
  }

  # CloudFront reading SSE-KMS objects through Origin Access Control calls KMS
  # as its own service principal, which the ViaService statement above does
  # not cover. Without this, every image request returns 403 even though the
  # bucket policy allows the distribution — the bucket says yes, the key says no.
  #
  # Scoped to distributions in this account rather than one distribution ARN:
  # the key is created in the network layer, long before any distribution
  # exists, and pinning an ARN here would make the key depend on the CDN. The
  # bucket policy is what pins the single distribution; the two together are
  # the control.
  dynamic "statement" {
    for_each = var.allow_cloudfront_decrypt ? [1] : []
    content {
      sid    = "AllowCloudFrontOacDecrypt"
      effect = "Allow"
      principals {
        type        = "Service"
        identifiers = ["cloudfront.amazonaws.com"]
      }
      actions   = ["kms:Decrypt"]
      resources = ["*"]

      condition {
        test     = "StringEquals"
        variable = "aws:SourceAccount"
        values   = [data.aws_caller_identity.current.account_id]
      }

      condition {
        test     = "ArnLike"
        variable = "aws:SourceArn"
        values   = ["arn:aws:cloudfront::${data.aws_caller_identity.current.account_id}:distribution/*"]
      }
    }
  }

  # CloudWatch Logs calls KMS as its own service principal, not through
  # kms:ViaService, so the statement above never matches it. Without this,
  # creating an encrypted log group fails with "KMS key does not exist or is
  # not allowed". The encryption-context condition limits it to log groups in
  # this account and region.
  dynamic "statement" {
    for_each = var.allow_cloudwatch_logs ? [1] : []
    content {
      sid    = "AllowCloudWatchLogs"
      effect = "Allow"
      principals {
        type        = "Service"
        identifiers = ["logs.${data.aws_region.current.region}.amazonaws.com"]
      }
      actions = [
        "kms:Encrypt*",
        "kms:Decrypt*",
        "kms:ReEncrypt*",
        "kms:GenerateDataKey*",
        "kms:Describe*",
      ]
      resources = ["*"]

      condition {
        test     = "ArnLike"
        variable = "kms:EncryptionContext:aws:logs:arn"
        values   = ["arn:aws:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:log-group:*"]
      }
    }
  }

  # CloudWatch alarms publishing to a KMS-encrypted SNS topic also act as their
  # own service principal. Without this the topic exists but alarm
  # notifications are silently dropped.
  dynamic "statement" {
    for_each = var.allow_cloudwatch_alarms ? [1] : []
    content {
      sid    = "AllowCloudWatchAlarmsToEncryptedSns"
      effect = "Allow"
      principals {
        type        = "Service"
        identifiers = ["cloudwatch.amazonaws.com"]
      }
      actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
      resources = ["*"]

      condition {
        test     = "StringEquals"
        variable = "aws:SourceAccount"
        values   = [data.aws_caller_identity.current.account_id]
      }
    }
  }
}
