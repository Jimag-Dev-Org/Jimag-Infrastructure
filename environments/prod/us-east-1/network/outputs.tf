output "vpc_id" {
  description = "VPC ID."
  value       = module.network.vpc_id
}

output "private_subnet_ids" {
  description = "Private subnet IDs."
  value       = module.network.private_subnet_ids
}

output "kms_key_arn" {
  description = "Environment CMK."
  value       = module.kms.key_arn
}

output "nat_gateway_public_ips" {
  description = "Source addresses for outbound traffic."
  value       = module.network.nat_gateway_public_ips
}

output "certificate_arn" {
  description = "ACM certificate ARN, or null where cert-manager is used instead."
  value       = var.enable_acm_certificate ? module.certificate[0].certificate_arn : null
}

output "workload_log_group_name" {
  description = "CloudWatch log group for container logs."
  value       = module.observability.workload_log_group_name
}

output "alarm_topic_arn" {
  description = "SNS topic for alarms."
  value       = module.observability.alarm_topic_arn
}
