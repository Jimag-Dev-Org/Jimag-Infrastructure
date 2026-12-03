output "key_id" {
  description = "KMS key ID."
  value       = aws_kms_key.this.key_id
}

output "key_arn" {
  description = "KMS key ARN. This is what other resources reference."
  value       = aws_kms_key.this.arn
}

output "alias_name" {
  description = "Key alias, e.g. alias/jimag-dev-platform."
  value       = aws_kms_alias.this.name
}
