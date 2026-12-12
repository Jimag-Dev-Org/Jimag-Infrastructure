# bootstrap/github-oidc-iam

GitHub Actions OIDC identities for the Jimag Autos platform. This root is applied
once, by a human with administrative credentials, before any environment exists.
Nothing else in the repository can function until it has been applied.

## Why three roles

The original design was a single role, `Githubrole-forinfra`, holding `iam:*`,
`ec2:*`, `s3:*`, `kms:*` and `secretsmanager:*` on `Resource = "*"`. It was
assumable from four **public** repositories, on both branch and `pull_request`
subjects, and separately granted `AmazonEKSClusterAdminPolicy` on the cluster.
Any workflow in any of those repositories could reach full account
administration, and a `workflow_dispatch` destroy job was wired to it with no
approval gate. checkov flagged that one policy under seven distinct rules.

| Role | Assumable from | Holds |
|---|---|---|
| `jimag-gha-tf-plan` | `Jimag-Infrastructure`, any branch **and pull requests** | `ReadOnlyAccess`, state read, lock write |
| `jimag-gha-tf-apply` | `Jimag-Infrastructure`, default branch **or a GitHub Environment** | scoped write across ec2/eks/rds/s3/ecr/ssm/acm, IAM confined to `jimag-*` |
| `jimag-gha-ecr-push` | `inventory-svc`, `car-website-frontend` | ECR push to `jimag-*` only |

Pull requests reach only the read-only role. Write access is reachable only
through a GitHub Environment, so the Environment's required-reviewer rule gates
AWS mutation itself rather than merely gating which branch a workflow runs on.

## Guardrails

`jimag-ci-guardrails` is attached to all three roles. A `Deny` cannot be
overridden by any `Allow`, so these hold even if a future policy is written too
broadly. It denies IAM user creation, `organizations:*` and `account:*`,
permissions-boundary removal, OIDC provider tampering, any modification of these
three roles by themselves, destruction of the state bucket, and
`secretsmanager:GetSecretValue`.

That last one is load-bearing. Terraform must never learn a secret value,
because anything it learns is written to state in plaintext. RDS manages its own
master password and the cluster reads secrets through External Secrets. Denying
the read at the IAM layer means the rule survives someone later reintroducing a
data source that tries to read one.

## The permissions boundary

`jimag-workload-boundary` caps every IAM role CI creates. `iam:CreateRole` is
allowed only when the call carries this exact boundary — IAM itself refuses a
create without it.

**This has a consequence for callers.** Any module that creates a role must set
it, or apply fails with `AccessDenied` on `iam:CreateRole`:

```hcl
module "eks" {
  iam_role_permissions_boundary = data.aws_ssm_parameter.workload_boundary_arn.value
  # and the same on node group and IRSA roles
}
```

The ARN is published as an output and should be read from SSM by environment
roots rather than hardcoded.

## Inputs

| Variable | Default | Purpose |
|---|---|---|
| `aws_region` | `us-east-1` | Region for these IAM resources |
| `github_org` | `Jimag-Dev-Org` | Organisation owning the repositories |
| `infra_repo` | `Jimag-Infrastructure` | The only repo that may run Terraform |
| `app_repos` | inventory-svc, car-website-frontend | Repos that may push images |
| `apply_branches` | `["main"]` | Branches that may assume the apply role |
| `apply_environments` | `["dev", "prod"]` | GitHub Environments that may assume it |
| `allowed_regions` | us-east-1, us-west-2 | Regions the apply role may act in |
| `hosted_zone_id` | *(required)* | Scopes Route53 write for ACM validation |

## Outputs

`tf_plan_role_arn`, `tf_apply_role_arn`, `ecr_push_role_arn`,
`workload_boundary_policy_arn`.

## How to run

```bash
terraform init
terraform plan      # review before applying: this root grants AWS access
terraform apply
```

Then publish the ARNs to GitHub. See `docs/adr/0001-split-ci-iam-roles.md` for
the commands and for what changes in each repository's workflows.

## Verification

```bash
make check          # from the repository root
```

`tests/iam.tftest.hcl` asserts that the plan role carries no write action and no
unconstrained `Resource = "*"`, that the apply role is not assumable from a pull
request, and that role creation requires the boundary. These run with
`mock_provider` and need no credentials.
