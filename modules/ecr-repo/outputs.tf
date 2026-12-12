output "repository_url" {
  description = "Full repository URL, e.g. <account>.dkr.ecr.<region>.amazonaws.com/<name>. This is what the GitOps image transformer targets."
  value       = aws_ecr_repository.this.repository_url
}

output "repository_arn" {
  description = "Repository ARN, for scoping IAM policies."
  value       = aws_ecr_repository.this.arn
}

output "repository_name" {
  description = "Repository name."
  value       = aws_ecr_repository.this.name
}
