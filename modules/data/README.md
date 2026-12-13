# data

Postgres, the car-images bucket, ECR repositories, and the SSM parameters this
layer publishes downstream.

Highest blast radius of the four layers. Changes rarely; holds the only state
that can't be rebuilt from Git.

## Usage

```hcl
module "data" {
  source = "../../../../modules/data"

  name_prefix           = "jimag-prod"
  kms_key_arn           = local.kms_key_arn
  vpc_id                = local.vpc_id
  private_subnet_ids    = local.private_subnet_ids
  database_client_cidrs = [local.vpc_cidr_block]

  ecr_repository_names = ["inventory-svc", "car-website-frontend"]
}
```

## Inputs

Required: `name_prefix`, `kms_key_arn`, `vpc_id`, `private_subnet_ids`,
`database_client_cidrs`.

Defaults are production-safe and relaxed per environment in `tfvars`:

| Name | Default |
|---|---|
| `db_instance_class` | `db.t3.micro` |
| `db_engine_version` | `17` (major only; AWS applies minor patches) |
| `db_multi_az` | `true` |
| `db_backup_retention_period` | `7` |
| `db_deletion_protection` | `true` |
| `db_skip_final_snapshot` | `false` |
| `images_bucket_force_destroy` | `false` |
| `images_noncurrent_version_expiration_days` | `30` |
| `ecr_repository_names` | `[]` |
| `replicate_images_to_bucket_arn` | `null` |
| `replication_destination_kms_key_arn` | `null` |

## Outputs

`db_instance_arn`, `db_instance_identifier`, `db_instance_address`,
`db_master_user_secret_arn`, `db_security_group_id`, `images_bucket_id`,
`images_bucket_arn`, `ecr_repository_urls`, `ecr_repository_arns`

## Notes

- RDS generates and rotates the master password. Terraform never reads it — see
  [ADR 0002](../../docs/adr/0002-secrets-never-enter-state.md). There's no
  `password` argument here and a test asserts there never is.
- The database has no egress rule. It has no reason to originate connections,
  and without one there's nowhere to exfiltrate to. Backups and replication are
  AWS-internal and unaffected.
- `db_backup_retention_period` is the PITR window, so it's an RPO decision.
  Validation refuses `0`, which would also block read replicas.
- `db_instance_arn` is load-bearing: the ExternalSecret finds the RDS-managed
  credential by matching it as a tag, since the secret's own name
  (`rds!db-<resource-id>`) isn't predictable.
- Set `replicate_images_to_bucket_arn` only in the primary region. KMS keys are
  regional, so the destination key ARN is required too.
