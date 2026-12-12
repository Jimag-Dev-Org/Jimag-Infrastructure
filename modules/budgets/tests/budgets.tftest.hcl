# Runs without credentials.

provider "aws" {
  region                      = "us-east-1"
  access_key                  = "mock-access-key"
  secret_key                  = "mock-secret-key"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
}

variables {
  name_prefix       = "jimag-test"
  alert_emails      = ["alerts@example.com"]
  monthly_limit_usd = 150
  daily_limit_usd   = 40
}

run "monthly_alerts_on_actual_and_forecast" {
  command = plan

  assert {
    condition     = length(aws_budgets_budget.monthly.notification) == 4
    error_message = "Expected three ACTUAL thresholds plus one FORECASTED alert."
  }

  # The forecast alert is what catches a forgotten environment early.
  assert {
    condition     = anytrue([for n in aws_budgets_budget.monthly.notification : n.notification_type == "FORECASTED"])
    error_message = "The monthly budget has no forecast alert."
  }

  assert {
    condition     = alltrue([for n in aws_budgets_budget.monthly.notification : contains(n.subscriber_email_addresses, "alerts@example.com")])
    error_message = "A monthly notification has no subscriber."
  }
}

run "daily_runaway_budget_exists" {
  command = plan

  assert {
    condition     = aws_budgets_budget.daily.time_unit == "DAILY" && aws_budgets_budget.daily.limit_amount == "40"
    error_message = "The daily budget is missing or has the wrong limit."
  }
}

run "anomaly_detection_emails_every_recipient" {
  command = plan

  variables {
    alert_emails = ["a@example.com", "b@example.com"]
  }

  assert {
    condition     = length(aws_ce_anomaly_subscription.email[0].subscriber) == 2
    error_message = "Not every alert email is subscribed to anomalies."
  }
}

run "anomaly_detection_can_be_turned_off" {
  command = plan

  variables {
    enable_anomaly_detection = false
  }

  assert {
    condition     = length(aws_ce_anomaly_monitor.services) == 0 && length(aws_ce_anomaly_subscription.email) == 0
    error_message = "Anomaly resources exist with enable_anomaly_detection = false."
  }
}

run "no_recipients_is_rejected" {
  command = plan

  variables {
    alert_emails = []
  }

  expect_failures = [var.alert_emails]
}

run "uses_an_existing_monitor_when_given" {
  command = plan

  variables {
    existing_anomaly_monitor_arn = "arn:aws:ce::123456789012:anomalymonitor/00000000-0000-0000-0000-000000000000"
  }

  assert {
    condition     = length(aws_ce_anomaly_monitor.services) == 0
    error_message = "A second monitor would be created despite an existing one."
  }

  assert {
    condition     = one(aws_ce_anomaly_subscription.email[0].monitor_arn_list) == "arn:aws:ce::123456789012:anomalymonitor/00000000-0000-0000-0000-000000000000"
    error_message = "The subscription does not watch the existing monitor."
  }
}
