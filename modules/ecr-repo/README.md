# ecr-repo

One ECR repository with immutable tags, KMS encryption and a lifecycle policy.

## Usage

```hcl
module "ecr" {
  source = "../ecr-repo"

  name        = "jimag-prod-inventory-svc"
  kms_key_arn = module.kms.key_arn
}
```

## Inputs

| Name | Type | Default | Required |
|---|---|---|---|
| `name` | string | — | yes |
| `kms_key_arn` | string | — | yes |
| `image_tag_mutability` | string | `IMMUTABLE` | no |
| `untagged_image_expiry_days` | number | `7` | no |
| `max_tagged_images` | number | `50` | no |
| `pull_principal_arns` | list(string) | `[]` | no |

## Outputs

`repository_url`, `repository_arn`, `repository_name`

## Notes

- Tags are immutable. Re-pushing an existing tag fails instead of silently
  replacing what's running. CI tags with `dev-<sha>`, so this costs nothing.
- Retention is a rollback constraint, not just cost — an expired image is a
  rollback target you no longer have. Validation refuses fewer than 10.
- Repository names must match what the GitOps overlays reference
  (`jimag-<env>-inventory-svc`). The Kustomize `images:` transformer matches on
  name; rename here and tag bumps stop applying silently.
