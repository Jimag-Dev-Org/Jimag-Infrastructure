output "external_secrets_role_arn" {
  description = "IRSA role for External Secrets."
  value       = module.identity.external_secrets_role_arn
}

output "inventory_svc_role_arn" {
  description = "IRSA role for the inventory service."
  value       = module.identity.inventory_svc_role_arn
}

output "alb_controller_role_arn" {
  description = "IRSA role for the AWS Load Balancer Controller, or null in dev."
  value       = module.identity.alb_controller_role_arn
}
