output "tf_plan_role_arn" {
  description = "Role for terraform plan. Set as AWS_PLAN_ROLE_ARN in Jimag-Infrastructure."
  value       = aws_iam_role.tf_plan.arn
}

output "tf_apply_role_arn" {
  description = "Role for terraform apply. Set as AWS_APPLY_ROLE_ARN in Jimag-Infrastructure."
  value       = aws_iam_role.tf_apply.arn
}

output "ecr_push_role_arn" {
  description = "Role for image push. Set as AWS_ECR_ROLE_ARN in inventory-svc and car-website-frontend."
  value       = aws_iam_role.ecr_push.arn
}

output "workload_boundary_policy_arn" {
  description = <<-EOT
    Permissions boundary that every IAM role created by CI must carry. Pass this
    to the EKS module as iam_role_permissions_boundary and set it on every IRSA
    role, or iam:CreateRole will be refused.
  EOT
  value       = aws_iam_policy.workload_boundary.arn
}
