output "db_instance_arn" {
  description = "RDS instance ARN. External Secrets matches on this as a tag value to find the RDS-managed credential."
  value       = aws_db_instance.this.arn
}

output "db_instance_identifier" {
  description = "RDS instance identifier."
  value       = aws_db_instance.this.identifier
}

output "db_instance_address" {
  description = "RDS endpoint hostname."
  value       = aws_db_instance.this.address
}

output "db_master_user_secret_arn" {
  description = "ARN of the RDS-managed credential in Secrets Manager. An ARN, not a value — Terraform never reads what is inside. Null on a read replica, which inherits its source's credential."
  value       = local.is_replica ? null : aws_db_instance.this.master_user_secret[0].secret_arn
}

output "is_read_replica" {
  description = "Whether this database is a cross-region replica rather than a primary."
  value       = local.is_replica
}

output "db_security_group_id" {
  description = "Security group attached to the database."
  value       = aws_security_group.database.id
}

output "images_bucket_id" {
  description = "Car images bucket name."
  value       = aws_s3_bucket.images.id
}

output "images_bucket_regional_domain_name" {
  description = "Regional endpoint for the images bucket; the CloudFront origin."
  value       = aws_s3_bucket.images.bucket_regional_domain_name
}

output "images_bucket_arn" {
  description = "Car images bucket ARN. Scope IRSA policies with this rather than rebuilding the ARN from a literal."
  value       = aws_s3_bucket.images.arn
}

output "ecr_repository_urls" {
  description = "Map of logical name to repository URL."
  value       = { for k, m in module.ecr : k => m.repository_url }
}

output "ecr_repository_arns" {
  description = "Map of logical name to repository ARN."
  value       = { for k, m in module.ecr : k => m.repository_arn }
}
