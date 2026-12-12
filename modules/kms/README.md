# kms

Customer-managed KMS key for one environment. Used by SSM, RDS, S3 and ECR.

## Usage

```hcl
module "kms" {
  source = "../../../../modules/kms"

  name        = "jimag-prod-platform"
  description = "Encrypts SSM, RDS, S3 and ECR for prod"

  service_principals = [
    "ssm.${var.aws_region}.amazonaws.com",
    "rds.${var.aws_region}.amazonaws.com",
    "s3.${var.aws_region}.amazonaws.com",
    "ecr.${var.aws_region}.amazonaws.com",
  ]

  administrator_arns = [local.ci_apply_role_arn]
}
```

## Inputs

| Name | Type | Default | Required |
|---|---|---|---|
| `name` | string | — | yes |
| `description` | string | — | yes |
| `service_principals` | list(string) | `[]` | no |
| `administrator_arns` | list(string) | `[]` | no |
| `deletion_window_in_days` | number | `30` | no |
| `enable_key_rotation` | bool | `true` | no |

## Outputs

`key_id`, `key_arn`, `alias_name`

## Notes

- The key policy grants use to `Principal: "*"` but conditions it on both
  `kms:ViaService` and `kms:CallerAccount`. Dropping `CallerAccount` would let
  any AWS account use the key through those services.
- `ViaService` values are regional. A key in `us-east-1` can't serve a service in
  `us-west-2` — each region gets its own key.
- Deleting a key destroys every ciphertext it protects. The deletion window is
  the only safety net; validation refuses anything under 7 days.
