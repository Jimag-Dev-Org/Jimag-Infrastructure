# Jimag-Infrastructure

Terraform for the Jimag Autos marketplace platform on AWS.

Paired with [Jimag-GitOps](https://github.com/Jimag-Dev-Org/Jimag-GitOps).
The boundary between them is the single most important thing to understand here:

> **Terraform owns AWS. ArgoCD owns the cluster.**
>
> Terraform provisions VPC, EKS, RDS, S3, ECR, IAM and DNS — and installs
> exactly one thing *inside* the cluster: ArgoCD. Everything else that runs on
> the cluster is an ArgoCD Application defined in Jimag-GitOps.

## Layout

```
bootstrap/          applied once, by hand, before anything else exists
modules/            reusable building blocks; never declare a backend
environments/       one state file per environment, region and layer
  global/           account-level singletons (Route53 zone lookup)
  dev/us-east-1/
  prod/us-east-1/   primary
  prod/us-west-2/   DR standby
docs/               architecture, decisions, disaster recovery
tests/              terraform test, mocked providers, no credentials
```

Region sits *below* environment. `prod/us-west-2` is production in a second
region, not a second production environment.

## Getting started

```bash
make check      # fmt, drift, validate, lint, scan, test — no credentials, no cost
make roots      # list every Terraform root and module
make help       # everything else
```

Apply order within an environment is `network → data → platform → identity →
gitops`. Each layer publishes what the next reads from SSM Parameter Store.

`make check` is the gate. Run it before every commit; CI runs the identical
target, so it cannot disagree with your machine.

Applying anything requires credentials and creates real cost — see
[docs/getting-started.md](docs/getting-started.md). Nothing in this repository is
currently applied to AWS.

## Where to read next

| If you want to know | Read |
|---|---|
| How the pieces fit together on AWS | [docs/infra-aws-architecture.md](docs/infra-aws-architecture.md) *(stale — rewritten in Phase 3)* |
| Why something is built the way it is | [docs/adr/](docs/adr/) |
| What is deliberately unfinished | [docs/known-gaps.md](docs/known-gaps.md) |
| Problems hit while building, and how they were solved | [docs/engineering-notes.md](docs/engineering-notes.md) |
| What happens when a region fails | [docs/dr/strategy.md](docs/dr/strategy.md) |
| What the checks reported before hardening | [docs/baseline-2026-09-08.md](docs/baseline-2026-09-08.md) |

## Conventions that are not obvious

- **Terraform never learns a secret.** State is plaintext; `sensitive = true`
  only hides values from output. See [ADR 0002](docs/adr/0002-secrets-never-enter-state.md).
- **CI has three identities, not one** — plan (read-only, safe from pull
  requests), apply (Environment-gated), and image push. See
  [ADR 0001](docs/adr/0001-split-ci-iam-roles.md).
- **Every role CI creates carries a permissions boundary.** Modules that create
  roles must set it, or apply fails with `AccessDenied`.
- **The `jimagcars.com` hosted zone is read, never managed.** A `destroy` would
  otherwise change the domain's nameservers.
- **Environment roots are deliberately identical per layer.** Only `backend.tf`
  and `terraform.tfvars` differ, and `make drift` enforces it. The duplication,
  its costs, and when a wrapper like Terragrunt would earn its place are set out
  in [ADR 0004](docs/adr/0004-plain-terraform-layered-roots.md).
