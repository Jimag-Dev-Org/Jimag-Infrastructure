# Getting started

## Prerequisites

```bash
brew install terraform kind kubeconform yq trivy
brew install terraform-linters/tap/tflint
brew install aquasecurity/trivy/trivy
pipx install checkov==3.3.11
```

Terraform version is pinned in `.terraform-version` (1.15.8). `make tools` warns
if yours differs.

## Running the checks

Everything below runs **without AWS credentials and costs nothing**.

```bash
make check
```

| Stage | What it does |
|---|---|
| `fmt` | `terraform fmt -check -recursive` |
| `drift` | Asserts environment roots have not diverged |
| `validate` | `terraform init -backend=false` + `validate` in all 17 roots |
| `lint` | tflint with the AWS ruleset |
| `scan` | checkov |
| `test` | `terraform test` in every module |

First run is slow — 17 roots downloading providers. `TF_PLUGIN_CACHE_DIR` is set
by the Makefile, so subsequent runs are much faster.

## Applying, the first time

Applying creates real resources and real cost. Nothing in this repository is
currently applied.

### 1. Bootstrap (once, by a human with admin credentials)

```bash
cd bootstrap/github-oidc-iam
terraform init
terraform plan          # read it — this root grants AWS access
terraform apply
```

Then publish the ARNs to GitHub:

```bash
cd bootstrap/github-oidc-iam
gh secret set AWS_PLAN_ROLE_ARN  -R Jimag-Dev-Org/Jimag-Infrastructure \
  --body "$(terraform output -raw tf_plan_role_arn)"
gh secret set AWS_APPLY_ROLE_ARN -R Jimag-Dev-Org/Jimag-Infrastructure \
  --body "$(terraform output -raw tf_apply_role_arn)"

for repo in inventory-svc car-website-frontend; do
  gh secret set AWS_ECR_ROLE_ARN -R "Jimag-Dev-Org/$repo" \
    --body "$(terraform output -raw ecr_push_role_arn)"
done
```

Create two GitHub Environments on `Jimag-Infrastructure` — `dev` and
`destroy-dev` — each with a required reviewer. Without them the apply role
cannot be assumed: its trust policy keys on the environment subject, so the
approval is enforced by AWS rather than only by GitHub.

Retire the old `AWS_ROLE_ARN` secret once CI is green.

### 2. Global

```bash
cd environments/global/us-east-1
terraform init && terraform apply
```

Reads the existing `jimagcars.com` hosted zone and publishes its ID. It never
manages the zone — a destroy would change the domain's nameservers.

### 3. An environment

Layers apply in order. Each publishes what the next reads from SSM.

```bash
cd environments/dev/us-east-1
for layer in network data platform identity gitops; do
  ( cd $layer && terraform init && terraform apply )
done
```

For production, see [dr/strategy.md](dr/strategy.md#apply-order) — the DR
region's network layer must be applied before the primary's data layer, because
S3 replication names a key in the destination region.

## Tearing down

Reverse order: `gitops → identity → platform → data → network`.

`prod` has `deletion_protection = true` and `skip_final_snapshot = false`, so the
database will refuse to be destroyed. That is deliberate. Changing it is a
conscious act, not a flag you flip while in a hurry.

## Where things live

| | |
|---|---|
| Why something is built this way | [adr/](adr/) |
| Problems hit while building | [engineering-notes.md](engineering-notes.md) |
| What is deliberately unfinished | [known-gaps.md](known-gaps.md) |
| What happens when a region fails | [dr/strategy.md](dr/strategy.md) |
