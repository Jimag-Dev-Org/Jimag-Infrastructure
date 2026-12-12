output "hosted_zone_id" {
  description = "Route53 hosted zone ID."
  value       = data.aws_route53_zone.root.zone_id
}

output "hosted_zone_name_servers" {
  description = "Zone nameservers. Useful for confirming the registrar still points here."
  value       = data.aws_route53_zone.root.name_servers
}

output "budget_names" {
  description = "Account budgets."
  value       = module.budgets.budget_names
}

output "ecr_repository_urls" {
  description = "Shared registry, one repo per image."
  value       = { for k, m in module.ecr : k => m.repository_url }
}
