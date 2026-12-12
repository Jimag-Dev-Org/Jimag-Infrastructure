output "workload_log_group_name" {
  description = "Log group Fluent Bit writes to. Must match cloudWatchLogs.logGroupName in its values."
  value       = aws_cloudwatch_log_group.workloads.name
}

output "workload_log_group_arn" {
  description = "Log group ARN, for scoping the Fluent Bit IRSA policy."
  value       = aws_cloudwatch_log_group.workloads.arn
}

output "alarm_topic_arn" {
  description = "SNS topic for alarms. Alertmanager and CloudWatch alarms both publish here."
  value       = aws_sns_topic.alarms.arn
}
