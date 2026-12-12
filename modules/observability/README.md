# observability

The AWS side of observability: log groups, retention, encryption, and the alarm
topic.

Prometheus, Grafana and Fluent Bit themselves are ArgoCD Applications — they are
cluster workloads, not AWS resources. This module owns what they write *to*.

## Usage

```hcl
module "observability" {
  source = "../../../../modules/observability"

  name_prefix                 = "jimag-prod"
  kms_key_arn                 = module.kms.key_arn
  workload_log_retention_days = 90
  alarm_email                 = "platform@jimagcars.com"
}
```

## Inputs

| Name | Type | Default |
|---|---|---|
| `name_prefix` | string | required |
| `kms_key_arn` | string | required |
| `workload_log_retention_days` | number | `30` |
| `alarm_email` | string | `null` |

## Outputs

`workload_log_group_name`, `workload_log_group_arn`, `alarm_topic_arn`

## Notes

- The log group is created here, not by Fluent Bit (`autoCreateGroup: false`).
  A group Fluent Bit creates has no retention and no encryption, and retention
  can't be applied to logs that already expired.
- Retention validation rejects arbitrary numbers — CloudWatch accepts a fixed
  set, and `0` (never expire) is deliberately excluded.
- The error metric filter matches `$.level = "error"` in the JSON the apps emit.
  `default_value = 0` matters: without it the metric reports *no data* rather
  than zero, and alarms treat those differently.
