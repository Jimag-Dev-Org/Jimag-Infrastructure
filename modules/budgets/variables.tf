variable "name_prefix" {
  description = "Prefix for budget and monitor names, e.g. \"jimag\"."
  type        = string
  nullable    = false
}

variable "alert_emails" {
  description = "Who gets the alerts. Never committed: the repo is public, so it arrives as TF_VAR_budget_alert_emails from a GitHub secret."
  type        = list(string)
  nullable    = false

  validation {
    condition     = length(var.alert_emails) > 0 && alltrue([for e in var.alert_emails : can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", e))])
    error_message = "alert_emails needs at least one valid address. An alert nobody receives is not an alert."
  }
}

variable "monthly_limit_usd" {
  description = "Monthly spend ceiling for the whole account."
  type        = number

  validation {
    condition     = var.monthly_limit_usd > 0
    error_message = "monthly_limit_usd must be positive."
  }
}

variable "monthly_actual_thresholds" {
  description = "Percentages of the monthly limit that trigger an ACTUAL-spend email."
  type        = list(number)
  default     = [50, 80, 100]
}

variable "daily_limit_usd" {
  description = "Spend in one day above which something has probably run away."
  type        = number

  validation {
    condition     = var.daily_limit_usd > 0
    error_message = "daily_limit_usd must be positive."
  }
}

variable "enable_anomaly_detection" {
  description = "Create a Cost Anomaly Detection monitor. false if the account already has an AWS-services monitor."
  type        = bool
  default     = true
}

variable "existing_anomaly_monitor_arn" {
  description = "ARN of an AWS-services anomaly monitor the account already has. When set, no monitor is created and the subscription uses this one."
  type        = string
  default     = null
}

variable "anomaly_threshold_usd" {
  description = "Minimum unexpected spend, in dollars, worth an email."
  type        = number
  default     = 10
}
