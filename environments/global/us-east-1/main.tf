# Account-level singletons shared by every environment.
#
# The Route53 hosted zone, which every region's ACM certificate validates
# against, and the account's spend alerts.

# Read, never managed. The zone was created outside Terraform, and a destroy
# here would change the domain's nameservers — breaking DNS for every
# environment at once, with a propagation delay measured in hours.
data "aws_route53_zone" "root" {
  name         = var.root_domain_name
  private_zone = false
}

resource "aws_ssm_parameter" "hosted_zone_id" {
  #checkov:skip=CKV2_AWS_34:A public hosted zone ID is public information, visible in any DNS query. There is also no environment CMK at global scope.
  name        = "/jimag/dns/hosted-zone-id"
  description = "Route53 hosted zone for ${var.root_domain_name}. Read by each region's certificate."
  type        = "String"
  value       = data.aws_route53_zone.root.zone_id
}

resource "aws_ssm_parameter" "hosted_zone_name" {
  #checkov:skip=CKV2_AWS_34:A domain name is public information. See hosted_zone_id.
  name        = "/jimag/dns/hosted-zone-name"
  description = "Root domain name."
  type        = "String"
  value       = var.root_domain_name
}

# Applied first, before any environment, so a lab run is never unwatched.
module "budgets" {
  source = "../../../modules/budgets"

  name_prefix       = "jimag"
  alert_emails      = var.budget_alert_emails
  monthly_limit_usd = var.monthly_budget_usd
  daily_limit_usd   = var.daily_budget_usd

  enable_anomaly_detection     = var.enable_cost_anomaly_monitor
  existing_anomaly_monitor_arn = local.existing_anomaly_monitor_arn
}

data "aws_partition" "current" {}

locals {
  # Built from the monitor's ID so the account ID stays out of the repository.
  existing_anomaly_monitor_arn = var.existing_cost_anomaly_monitor_id == null ? null : "arn:${data.aws_partition.current.partition}:ce::${data.aws_caller_identity.current.account_id}:anomalymonitor/${var.existing_cost_anomaly_monitor_id}"
}
