aws_region       = "us-east-1"
root_domain_name = "jimagcars.com"
owner            = "platform"

# Lab budget: $40-65 a month. Alerts at 50% ($32.50), 80% ($52), 100%, and
# when the forecast passes $65. Full prod in both regions is ~$1.40/hour (~$34
# a day), so at this budget prod runs are hours, not days: apply, verify,
# destroy. Dev alone is far cheaper. A day over $25 means something ran away
# or prod was left up.
monthly_budget_usd = 65
daily_budget_usd   = 25

# AWS created Default-Services-Monitor in this account in 2023, and only one
# AWS-services monitor is allowed. Subscribe to it instead of creating another.
existing_cost_anomaly_monitor_id = "76c5bc01-8052-4304-91b4-599856b607c5"
