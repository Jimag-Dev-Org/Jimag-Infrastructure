# KMS keys and CloudFront for the apply role.
#
# Neither was here before: every KMS key (network layer, now the shared ECR key)
# and the image CDN had only ever been created by a local admin apply. From CI,
# the first apply would have failed with AccessDenied on kms:CreateKey.
#
# A managed policy rather than another inline one: a role's inline policies
# share a 10,240-character limit, and this role is close to it.

data "aws_iam_policy_document" "tf_apply_keys_edge" {
  #checkov:skip=CKV_AWS_356:kms:CreateKey and kms:ListKeys have no resource form. CreateKey is conditioned on the Project request tag.
  #checkov:skip=CKV_AWS_111:Same statements; key management itself is scoped by the Project resource tag.
  # CreateKey has no resource until the key exists. Requiring the project tag on
  # the request means CI can only create keys it will also be able to manage.
  statement {
    sid       = "CreateTaggedKeys"
    effect    = "Allow"
    actions   = ["kms:CreateKey", "kms:TagResource"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/Project"
      values   = ["jimag-autos"]
    }
  }

  # Key IDs are random, so keys are scoped by the tag every one of ours carries.
  statement {
    sid    = "ManageProjectKeys"
    effect = "Allow"
    actions = [
      "kms:DescribeKey",
      "kms:GetKeyPolicy",
      "kms:PutKeyPolicy",
      "kms:GetKeyRotationStatus",
      "kms:EnableKeyRotation",
      "kms:ListResourceTags",
      "kms:TagResource",
      "kms:UntagResource",
      "kms:UpdateKeyDescription",
      "kms:ScheduleKeyDeletion",
      "kms:CreateAlias",
      "kms:DeleteAlias",
      "kms:UpdateAlias",
    ]
    resources = ["arn:aws:kms:*:${local.account_id}:key/*"]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Project"
      values   = ["jimag-autos"]
    }
  }

  statement {
    sid       = "ProjectAliases"
    effect    = "Allow"
    actions   = ["kms:CreateAlias", "kms:DeleteAlias", "kms:UpdateAlias"]
    resources = ["arn:aws:kms:*:${local.account_id}:alias/${local.prefix}-*"]
  }

  statement {
    sid       = "ListKeys"
    effect    = "Allow"
    actions   = ["kms:ListKeys", "kms:ListAliases"]
    resources = ["*"]
  }

  # CloudFront is a global service with account-scoped ARNs. The image CDN is
  # the only distribution in the account.
  statement {
    sid       = "ManageImageCdn"
    effect    = "Allow"
    actions   = ["cloudfront:*"]
    resources = ["arn:aws:cloudfront::${local.account_id}:*"]
  }
}

resource "aws_iam_policy" "tf_apply_keys_edge" {
  name   = "${local.prefix}-tf-apply-keys-edge"
  policy = data.aws_iam_policy_document.tf_apply_keys_edge.json
}

resource "aws_iam_role_policy_attachment" "tf_apply_keys_edge" {
  role       = aws_iam_role.tf_apply.name
  policy_arn = aws_iam_policy.tf_apply_keys_edge.arn
}
