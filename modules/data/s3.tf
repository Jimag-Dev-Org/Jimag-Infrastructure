# Car images bucket. The app reads and writes through IRSA; browsers read via
# presigned URLs or CloudFront. Nothing is publicly readable.

locals {
  images_bucket_name = "${var.name_prefix}-car-images"

  # Derived rather than read back off the resource. Bucket names are
  # deterministic, and building the ARN here keeps the policy documents free of
  # plan-time unknowns -- so `terraform plan` shows the real IAM diff in a pull
  # request instead of "(known after apply)".
  images_bucket_arn = "arn:aws:s3:::${local.images_bucket_name}"
}

resource "aws_s3_bucket" "images" {
  #checkov:skip=CKV2_AWS_62:No consumer exists for bucket events. A notification with no subscriber looks like a control but is not one.
  #checkov:skip=CKV_AWS_18:Access logging needs a second bucket and is high volume for image serving. CloudTrail data events give the same trail. See docs/known-gaps.md.
  bucket        = local.images_bucket_name
  force_destroy = var.images_bucket_force_destroy
}

resource "aws_s3_bucket_public_access_block" "images" {
  bucket = aws_s3_bucket.images.id

  # All four. Presigned URLs and CloudFront work with public access blocked.
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "images" {
  bucket = aws_s3_bucket.images.id

  rule {
    # Disables ACLs; access is decided by policy alone.
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "images" {
  bucket = aws_s3_bucket.images.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = var.kms_key_arn
    }

    # Caches the data key per bucket instead of calling KMS per object.
    bucket_key_enabled = true
  }
}

# Required for replication, and makes an accidental overwrite recoverable.
resource "aws_s3_bucket_versioning" "images" {
  bucket = aws_s3_bucket.images.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "images" {
  bucket = aws_s3_bucket.images.id

  # Versioning without expiry grows without bound.
  rule {
    id     = "expire-noncurrent-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.images_noncurrent_version_expiration_days
    }
  }

  rule {
    id     = "abort-incomplete-uploads"
    status = "Enabled"

    filter {}

    # Failed uploads leave parts that are invisible but still billed.
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.images]
}

# The bucket policy is the only place TLS can be required.
data "aws_iam_policy_document" "images" {
  statement {
    sid    = "DenyInsecureTransport"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    actions   = ["s3:*"]
    resources = [local.images_bucket_arn, "${local.images_bucket_arn}/*"]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

# CloudFront reads objects through Origin Access Control. AWS:SourceArn pins it
# to one distribution, so another account's CloudFront cannot use this bucket as
# an origin.
data "aws_iam_policy_document" "images_cloudfront" {
  count = var.enable_cloudfront_access ? 1 : 0

  source_policy_documents = [data.aws_iam_policy_document.images.json]

  statement {
    sid    = "AllowCloudFrontRead"
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }

    actions   = ["s3:GetObject"]
    resources = ["${local.images_bucket_arn}/*"]

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [var.cloudfront_distribution_arn]
    }
  }
}

resource "aws_s3_bucket_policy" "images" {
  bucket = aws_s3_bucket.images.id

  # One policy per bucket. When CloudFront is in play its statement is merged
  # into the TLS-enforcing document rather than replacing it.
  policy = var.enable_cloudfront_access ? data.aws_iam_policy_document.images_cloudfront[0].json : data.aws_iam_policy_document.images.json

  # Must exist first, or S3 may reject the policy as public.
  depends_on = [aws_s3_bucket_public_access_block.images]
}

# ---------------------------------------------------------------------------
# Cross-region replication — configured ONLY in the primary region's root
# ---------------------------------------------------------------------------

locals {
  replication_enabled = var.replicate_images_to_bucket_arn != null
}

data "aws_iam_policy_document" "replication_assume" {
  count = local.replication_enabled ? 1 : 0

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["s3.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "replication" {
  count = local.replication_enabled ? 1 : 0

  statement {
    sid    = "ReadSource"
    effect = "Allow"
    actions = [
      "s3:GetReplicationConfiguration",
      "s3:ListBucket",
      "s3:GetObjectVersionForReplication",
      "s3:GetObjectVersionAcl",
      "s3:GetObjectVersionTagging",
    ]
    resources = [local.images_bucket_arn, "${local.images_bucket_arn}/*"]
  }

  statement {
    sid    = "WriteDestination"
    effect = "Allow"
    actions = [
      "s3:ReplicateObject",
      "s3:ReplicateDelete",
      "s3:ReplicateTags",
    ]
    resources = ["${var.replicate_images_to_bucket_arn}/*"]
  }

  # Replication decrypts with the source key and re-encrypts with the
  # destination key. KMS keys are regional, so both ARNs are needed.
  statement {
    sid       = "DecryptSource"
    effect    = "Allow"
    actions   = ["kms:Decrypt"]
    resources = [var.kms_key_arn]
  }

  statement {
    sid       = "EncryptDestination"
    effect    = "Allow"
    actions   = ["kms:Encrypt", "kms:GenerateDataKey"]
    resources = [var.replication_destination_kms_key_arn]
  }
}

resource "aws_iam_role" "replication" {
  count = local.replication_enabled ? 1 : 0

  name                 = "${var.name_prefix}-s3-replication"
  assume_role_policy   = data.aws_iam_policy_document.replication_assume[0].json
  permissions_boundary = var.permissions_boundary_arn
}

resource "aws_iam_role_policy" "replication" {
  count = local.replication_enabled ? 1 : 0

  name   = "${var.name_prefix}-s3-replication"
  role   = aws_iam_role.replication[0].id
  policy = data.aws_iam_policy_document.replication[0].json
}

resource "aws_s3_bucket_replication_configuration" "images" {
  count = local.replication_enabled ? 1 : 0

  bucket = aws_s3_bucket.images.id
  role   = aws_iam_role.replication[0].arn

  rule {
    id     = "replicate-all-to-dr"
    status = "Enabled"

    filter {}

    delete_marker_replication {
      # Without this, DR accumulates objects the primary has deleted.
      status = "Enabled"
    }

    destination {
      bucket        = var.replicate_images_to_bucket_arn
      storage_class = "STANDARD_IA"

      encryption_configuration {
        replica_kms_key_id = var.replication_destination_kms_key_arn
      }

      # RTC: 99.99% within 15 minutes, with metrics. Makes the RPO measurable.
      replication_time {
        status = "Enabled"
        time {
          minutes = 15
        }
      }

      metrics {
        status = "Enabled"
        event_threshold {
          minutes = 15
        }
      }
    }

    source_selection_criteria {
      sse_kms_encrypted_objects {
        status = "Enabled"
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.images]
}
