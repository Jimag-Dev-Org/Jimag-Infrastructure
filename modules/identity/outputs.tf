output "external_secrets_role_arn" {
  description = "IRSA role for External Secrets. Annotate the external-secrets ServiceAccount with it."
  value       = aws_iam_role.external_secrets.arn
}

output "inventory_svc_role_arn" {
  description = "IRSA role for the inventory service. Annotate its ServiceAccount with it."
  value       = aws_iam_role.inventory_svc.arn
}

output "alb_controller_role_arn" {
  description = "IRSA role for the AWS Load Balancer Controller, or null in environments that do not use an ALB."
  value       = var.enable_alb_controller ? aws_iam_role.alb_controller[0].arn : null
}

output "fluent_bit_role_arn" {
  description = "IRSA role for Fluent Bit. Annotate the fluent-bit ServiceAccount with it."
  value       = aws_iam_role.fluent_bit.arn
}
