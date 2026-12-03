aws_region       = "us-east-1"
root_domain_name = "jimagcars.com"
owner            = "platform"

# Sized for short lab runs: full prod in both regions is ~$1.40/hour (~$34 a
# day), so a three-day run lands near $100. A day over $45 means something
# scaled that shouldn't have. Raise both once this runs for real.
monthly_budget_usd = 150
daily_budget_usd   = 45
