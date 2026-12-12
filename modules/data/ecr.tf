# Names are prefixed here, so a root passes "inventory-svc" and gets
# jimag-<env>-inventory-svc, which is what the GitOps overlays reference.

module "ecr" {
  source = "../ecr-repo"

  for_each = toset(var.ecr_repository_names)

  name        = "${var.name_prefix}-${each.value}"
  kms_key_arn = var.kms_key_arn
}
