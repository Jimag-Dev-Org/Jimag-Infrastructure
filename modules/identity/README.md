# identity

IRSA roles and EKS access entries.

## Usage

```hcl
module "identity" {
  source = "../../../../modules/identity"

  name_prefix              = "jimag-prod"
  cluster_name             = local.cluster_name
  oidc_provider_arn        = local.oidc_provider_arn
  oidc_issuer_url          = local.oidc_issuer_url
  permissions_boundary_arn = local.workload_boundary_arn

  images_bucket_arn    = local.images_bucket_arn
  db_instance_arn      = local.db_instance_arn
  ssm_parameter_prefix = "/jimag-prod"
  kms_key_arn          = local.kms_key_arn

  enable_alb_controller        = true
  cluster_admin_principal_arns = [local.ci_apply_role_arn]
}
```

## Inputs

All required except `enable_alb_controller` (`false`) and
`cluster_admin_principal_arns` (`[]`).

## Outputs

`external_secrets_role_arn`, `inventory_svc_role_arn`, `alb_controller_role_arn`

## Notes

- Each trust policy pins an exact `sub`
  (`system:serviceaccount:<ns>:<sa>`). Without it, or with a wildcard, any pod in
  the cluster can assume the role. Tests assert this and that no `sub` contains
  a wildcard.
- `permissions_boundary_arn` is required. The CI apply role can only call
  `iam:CreateRole` when the boundary is attached, so omitting it fails at apply
  rather than producing an unbounded role. See
  [ADR 0001](../../docs/adr/0001-split-ci-iam-roles.md).
- External Secrets is scoped by tag to one database's credential. `ListSecrets`
  needs `*` because it takes no ARN; it returns metadata only.
- `enable_alb_controller` is production only. Dev uses ingress-nginx with
  cert-manager and has no ALB.
- `cluster_admin_principal_arns` should hold the apply role only. Cluster read
  access includes reading every Secret, so the plan role gets none.
- `oidc_issuer_url` accepts either form, with or without `https://`.
