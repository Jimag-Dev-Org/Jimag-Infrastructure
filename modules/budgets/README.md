# budgets

Account-wide spend alerts: a monthly budget, a daily "runaway" budget, and AWS
Cost Anomaly Detection. Used once, from `environments/global/us-east-1`.

```hcl
module "budgets" {
  source = "../../../modules/budgets"

  name_prefix       = "jimag"
  alert_emails      = var.budget_alert_emails
  monthly_limit_usd = 150
  daily_limit_usd   = 45
}
```

What fires when:

| Alert | Catches |
|---|---|
| Monthly 50/80/100% actual | Normal progress through the month |
| Monthly 100% forecast | Forgot to destroy prod; the forecast jumps within a day |
| Daily 100% actual | Something scaled out of control |
| Anomaly ≥ $10 | One service jumping, even while the total is under budget |

Emails never go in tfvars. The repos are public, so the address comes from the
`BUDGET_ALERT_EMAILS` GitHub secret in CI, or `TF_VAR_budget_alert_emails`
locally. AWS sends a confirmation email for anomaly subscriptions; nothing
arrives until it's accepted.

## Limits

These are alarms, not brakes. Billing data lags by up to ~8 hours, and nothing
here stops a resource. A hard stop would be a Budget Action that attaches a
deny-all SCP or stops tagged instances at 100%. That needs AWS Organizations
(Phase 5) and a decision about what's allowed to break automatically.

If `terraform apply` fails creating the anomaly monitor, the account already
has an AWS-services monitor (newer accounts get one by default). Set
`enable_anomaly_detection = false` and subscribe to the existing one.
