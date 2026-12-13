# Account-wide spend alerts. Covers the whole account, not just resources tagged
# Project = jimag-autos, because the bill you didn't expect usually comes from
# the thing nobody tagged.
#
# These are alarms, not brakes. Billing data lags by up to ~8 hours and nothing
# here stops a resource. See README for what a hard stop would take.

# The monthly ceiling. The FORECASTED alert is the one that catches "forgot to
# destroy prod": two idle days push the month's forecast over long before
# actual spend gets there.
resource "aws_budgets_budget" "monthly" {
  name         = "${var.name_prefix}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_limit_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  dynamic "notification" {
    for_each = var.monthly_actual_thresholds
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "PERCENTAGE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = var.alert_emails
    }
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = var.alert_emails
  }
}

# The runaway alarm. A normal lab day stays under this; a day over it means
# something scaled that shouldn't have, such as Karpenter launching nodes for
# pods that never schedule. AWS doesn't forecast daily budgets, so actual only.
resource "aws_budgets_budget" "daily" {
  name         = "${var.name_prefix}-daily"
  budget_type  = "COST"
  limit_amount = tostring(var.daily_limit_usd)
  limit_unit   = "USD"
  time_unit    = "DAILY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = var.alert_emails
  }
}

# Budgets only know thresholds. Anomaly detection learns the normal spend per
# service and flags a jump, e.g. NAT data processing tripling, even when the
# total is still under budget. Free.
#
# An account gets one AWS-services monitor, and AWS creates a default one in
# many accounts. Creating a second fails, so when one exists pass its ARN and
# only the subscription (threshold and recipients) is managed here.
resource "aws_ce_anomaly_monitor" "services" {
  count = var.enable_anomaly_detection && var.existing_anomaly_monitor_arn == null ? 1 : 0

  name              = "${var.name_prefix}-services"
  monitor_type      = "DIMENSIONAL"
  monitor_dimension = "SERVICE"
}

resource "aws_ce_anomaly_subscription" "email" {
  count = var.enable_anomaly_detection ? 1 : 0

  name             = "${var.name_prefix}-anomalies"
  frequency        = "DAILY" # email subscribers can't use IMMEDIATE; that needs SNS
  monitor_arn_list = [coalesce(var.existing_anomaly_monitor_arn, one(aws_ce_anomaly_monitor.services[*].arn))]

  # Ignore anomalies smaller than this many dollars of unexpected spend.
  threshold_expression {
    dimension {
      key           = "ANOMALY_TOTAL_IMPACT_ABSOLUTE"
      match_options = ["GREATER_THAN_OR_EQUAL"]
      values        = [tostring(var.anomaly_threshold_usd)]
    }
  }

  dynamic "subscriber" {
    for_each = var.alert_emails
    content {
      type    = "EMAIL"
      address = subscriber.value
    }
  }
}
