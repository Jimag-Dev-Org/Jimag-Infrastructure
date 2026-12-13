variable "aws_region" {
  description = "Region for this root. Route53 is global but the provider needs one."
  type        = string
  default     = "us-east-1"
}

variable "owner" {
  description = "Team accountable for these resources."
  type        = string
  default     = "platform"
}

variable "root_domain_name" {
  description = "Root domain. The hosted zone already exists and is read, never created."
  type        = string
  nullable    = false
}

variable "budget_alert_emails" {
  description = "Budget and anomaly alert recipients. Not in tfvars (public repo): set TF_VAR_budget_alert_emails='[\"you@example.com\"]' locally, or the BUDGET_ALERT_EMAILS secret in CI."
  type        = list(string)
  nullable    = false
}

variable "monthly_budget_usd" {
  description = "Monthly ceiling for the whole account."
  type        = number
}

variable "daily_budget_usd" {
  description = "One day's spend above this means something ran away."
  type        = number
}

variable "enable_cost_anomaly_monitor" {
  description = "false if the account already has an AWS-services anomaly monitor (one is allowed per account)."
  type        = bool
  default     = true
}

variable "existing_cost_anomaly_monitor_id" {
  description = "ID (the part after anomalymonitor/) of the account's existing AWS-services anomaly monitor, if AWS already created one. null creates a new monitor."
  type        = string
  default     = null
}

variable "ecr_repository_names" {
  description = "Shared image repositories, created as jimag-<name>."
  type        = list(string)
  default     = ["inventory-svc", "inventory-svc-migrate", "car-website-frontend"]
}
