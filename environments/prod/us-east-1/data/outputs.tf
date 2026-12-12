output "db_instance_arn" {
  description = "RDS instance ARN. External Secrets matches it as a tag to find the credential."
  value       = module.data.db_instance_arn
}

output "db_instance_address" {
  description = "RDS endpoint."
  value       = module.data.db_instance_address
}

output "images_bucket_arn" {
  description = "Car images bucket ARN."
  value       = module.data.images_bucket_arn
}

output "ecr_repository_urls" {
  description = "Repository URLs, keyed by logical name."
  value       = module.data.ecr_repository_urls
}

output "image_base_url" {
  description = "Set as PUBLIC_IMAGE_BASE / IMAGE_ORIGIN in GitOps."
  value       = var.images_domain_name == null ? null : "https://${var.images_domain_name}"
}
