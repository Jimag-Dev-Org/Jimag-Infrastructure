# The container registry is account-wide and long-lived. It used to live in
# each environment's data layer, so every lab destroy deleted the registry and
# every image in it. One repo per image, shared by all environments: CI builds
# once and every environment pins the same digest.

resource "aws_kms_key" "ecr" {
  description             = "jimag container images at rest"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.ecr_key.json
}

data "aws_caller_identity" "current" {}

# Account root only, which delegates to IAM. ECR itself uses grants it creates
# when a repository is made, so pushers and pullers need no key permissions.
data "aws_iam_policy_document" "ecr_key" {
  #checkov:skip=CKV_AWS_356:In a key policy, Resource "*" means this key. There is no narrower form.
  #checkov:skip=CKV_AWS_111:The account-root statement is required; KMS refuses a policy that locks everyone out.
  #checkov:skip=CKV_AWS_109:Same statement. Permission management is delegated to IAM, which is the point.
  statement {
    sid       = "AccountRootDelegatesToIam"
    effect    = "Allow"
    actions   = ["kms:*"]
    resources = ["*"]

    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }
}

resource "aws_kms_alias" "ecr" {
  name          = "alias/jimag-ecr"
  target_key_id = aws_kms_key.ecr.key_id
}

module "ecr" {
  source   = "../../../modules/ecr-repo"
  for_each = toset(var.ecr_repository_names)

  name        = "jimag-${each.value}"
  kms_key_arn = aws_kms_key.ecr.arn

  # cosign stores signatures and SBOM attestations as sha256-<digest> tags.
  mutability_exclusions = ["sha256-*"]

  # Release history: keep enough tagged images to roll back months, not days.
  max_tagged_images = 100
}
