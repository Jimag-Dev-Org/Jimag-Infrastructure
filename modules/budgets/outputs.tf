output "budget_names" {
  description = "Names of the monthly and daily budgets."
  value       = [aws_budgets_budget.monthly.name, aws_budgets_budget.daily.name]
}

output "anomaly_monitor_arn" {
  description = "Cost Anomaly Detection monitor ARN, or null if disabled."
  value       = try(aws_ce_anomaly_monitor.services[0].arn, null)
}
