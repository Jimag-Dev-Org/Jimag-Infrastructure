# The AWS half of observability.
#
# Prometheus, Grafana, Alertmanager and Fluent Bit are ArgoCD Applications in
# Jimag-GitOps — they are cluster workloads. What Terraform owns is the AWS
# resources they write to: log groups, retention, encryption and the alarm topic.
# See Jimag-GitOps/docs/adr/0003-observability-stack.md.

# Container logs land here. Created by Terraform rather than by Fluent Bit
# (autoCreateGroup is false in its values) so retention and encryption are set
# from the start — a group Fluent Bit creates has neither, and retention cannot
# be applied retroactively to logs already expired.
resource "aws_cloudwatch_log_group" "workloads" {
  #checkov:skip=CKV_AWS_338:Retention is var.workload_log_retention_days per environment. A one-year floor is a compliance default this platform has no requirement for yet.
  name              = "/aws/eks/${var.name_prefix}/workloads"
  retention_in_days = var.workload_log_retention_days
  kms_key_id        = var.kms_key_arn
}

resource "aws_sns_topic" "alarms" {
  name              = "${var.name_prefix}-alarms"
  kms_master_key_id = var.kms_key_arn
}

resource "aws_sns_topic_subscription" "alarm_email" {
  count = var.alarm_email != null ? 1 : 0

  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

# Metric filters turn log lines into alarmable numbers. This one exists because
# a pod that cannot reach the database logs before it fails its readiness probe,
# so the log is the earlier signal.
resource "aws_cloudwatch_log_metric_filter" "application_errors" {
  name           = "${var.name_prefix}-application-errors"
  log_group_name = aws_cloudwatch_log_group.workloads.name

  # Matches the structured JSON the applications emit —
  # see inventory-svc/doc/logging-inventory-svc.md.
  pattern = "{ $.level = \"error\" }"

  metric_transformation {
    name      = "ApplicationErrors"
    namespace = "Jimag/${var.name_prefix}"
    value     = "1"
    unit      = "Count"
    # Without this the metric reports no data rather than zero when nothing is
    # wrong, and an alarm on missing data behaves differently from one on zero.
    default_value = 0
  }
}
