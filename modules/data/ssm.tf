# Published for downstream layers and the cluster.
#
# Layers communicate through Parameter Store, not terraform_remote_state, which
# would couple a root to another root's internal structure.
#
# None of this is a credential, but it is SecureString anyway.

locals {
  ssm_prefix = "/${var.name_prefix}/inventory/db"

  published = {
    "${local.ssm_prefix}/host"         = aws_db_instance.this.address
    "${local.ssm_prefix}/port"         = tostring(aws_db_instance.this.port)
    "${local.ssm_prefix}/name"         = aws_db_instance.this.db_name
    "${local.ssm_prefix}/instance-arn" = aws_db_instance.this.arn

    "/${var.name_prefix}/images/bucket"     = aws_s3_bucket.images.id
    "/${var.name_prefix}/images/bucket-arn" = aws_s3_bucket.images.arn
  }
}

resource "aws_ssm_parameter" "published" {
  for_each = local.published

  name  = each.key
  type  = "SecureString"
  value = each.value

  key_id      = var.kms_key_arn
  description = "Published by the data layer for ${var.name_prefix}."
}
