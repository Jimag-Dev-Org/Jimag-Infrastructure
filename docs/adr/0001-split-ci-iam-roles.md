# 1. Split the CI IAM role into plan, apply and image-push

- **Status:** accepted
- **Date:** 2026-09-08

## Context

A single IAM role, `Githubrole-forinfra`, served every pipeline in the platform.
It held:

```hcl
Action = ["ec2:*", "eks:*", "iam:*", "rds:*", "s3:*", "logs:*",
          "ecr:*", "secretsmanager:*", "kms:*", ...]
Resource = "*"
```

Its trust policy admitted four repositories — `Jimag-Infrastructure`,
`inventory-svc`, `car-website-frontend` and `Jimag-GitOps` — on both
`ref:refs/heads/{develop,main}` **and** `pull_request` subjects. All four are
public. The same role was separately granted `AmazonEKSClusterAdminPolicy` on
the dev cluster, and a `workflow_dispatch` job would run
`terraform destroy -auto-approve` with it and no approval gate.

The consequences compound:

- `iam:*` on `*` is unconditional privilege escalation. A job holding it can
  create a role with `AdministratorAccess` and assume it, so every other
  restriction in the policy is decorative.
- A CI job whose only real need was `docker push` could delete the RDS instance.
- The `pull_request` subject meant a workflow triggered by a pull request could
  assume a role with full account administration.
- Because the role could read Secrets Manager, and because Terraform wrote a
  binary plan to a downloadable GitHub artifact on every pull request, secret
  material had a path out of the account.

checkov flagged this one policy under seven distinct rules: `CKV_AWS_286`
(privilege escalation), `287` (credentials exposure), `288` (data exfiltration),
`289` (permissions management), `290` (write without constraints), `355`
(`*` as resource) and `CKV2_AWS_40` (full IAM privileges).

## Options considered

**Keep one role, narrow the policy.** Simplest change, but it cannot express
the property that matters: a pull request must not be able to write. One role
means one permission set, and plan legitimately needs broad *read*.

**One role per repository.** Solves the app-repo blast radius but not the
pull-request problem, and multiplies the number of policies to keep correct.

**Split by capability, and gate write access behind a GitHub Environment.**
Chosen. The split follows what each pipeline actually does rather than who owns
it, and the Environment gate moves the approval requirement from GitHub-only
enforcement to something AWS itself checks.

## Decision

Three roles:

| Role | Trust subject | Holds |
|---|---|---|
| `jimag-gha-tf-plan` | `Jimag-Infrastructure`, any branch **and pull requests** | `ReadOnlyAccess`, state read, lock write only |
| `jimag-gha-tf-apply` | `Jimag-Infrastructure`, default branch **or `environment:*`** | scoped write; IAM confined to `jimag-*` |
| `jimag-gha-ecr-push` | `inventory-svc`, `car-website-frontend` | ECR push to `jimag-*` |

Supporting decisions:

**Write access is reachable only through a GitHub Environment.** The apply job
declares `environment: dev`, which makes GitHub mint an OIDC token with subject
`repo:Jimag-Dev-Org/Jimag-Infrastructure:environment:dev`. That is what the role
trusts. A required reviewer on the Environment therefore gates the AWS
credential itself — bypassing the approval does not merely skip a UI step, it
produces a token AWS will refuse.

**A permissions boundary is mandatory on every role CI creates.**
`iam:CreateRole` is allowed only when the call carries
`jimag-workload-boundary`. IAM refuses the create otherwise. Without this,
"can create a role" and "is an administrator" are the same sentence.

**Reading a secret value is denied outright**, on all three roles, by a `Deny`
that no `Allow` can override. Terraform must never learn a secret, because
anything it learns is written to state in plaintext. Enforcing it in IAM means
the property survives someone later adding a data source that tries.

**The plan role may take the state lock but not write state.** `s3:PutObject`
and `s3:DeleteObject` are scoped to `*.tflock`. The alternative, running plan
with `-lock=false`, risks reading state mid-write.

**Policy ARNs are derived, not referenced.** Role and policy ARNs are built from
the account ID and a fixed name in `locals` rather than read back off the
resources. This keeps the policy documents free of plan-time unknowns, so
`terraform plan` shows the real IAM diff in a pull request instead of
`(known after apply)` — the difference between a reviewable IAM change and an
unreviewable one.

## Consequences

**Every module that creates an IAM role must set the permissions boundary**, or
apply fails with `AccessDenied` on `iam:CreateRole`. This affects the EKS module
(`iam_role_permissions_boundary`), its node groups, and every IRSA role. The
boundary ARN is published as an output and should be read from SSM by
environment roots.

**Three GitHub secrets replace one.** `AWS_ROLE_ARN` is retired in favour of
`AWS_PLAN_ROLE_ARN` and `AWS_APPLY_ROLE_ARN` in `Jimag-Infrastructure`, and
`AWS_ECR_ROLE_ARN` in the two application repositories. CI in all three
repositories fails until these are set.

**Two GitHub Environments must exist**: `dev` (gates apply) and `destroy-dev`
(gates teardown), each with a required reviewer. Without them the Environment
subject is never minted and apply cannot assume the role.

**The old role is deleted.** `aws_iam_role.github_terraform` and its policy are
removed from this root, so the next apply destroys them. The EKS access entry in
`live/dev/us-east-1/eks-access.tf` now points at the apply role; the plan role is
deliberately granted no cluster access at all, because read access to a cluster
includes reading every Secret in it.

**Plans are no longer passed between jobs.** The apply job re-plans and applies
in one step, which removes the downloadable plan artifact.

## Verification

`terraform/bootstrap/github-oidc-iam/tests/iam.tftest.hcl` — 7 tests, no
credentials, asserting: the plan role holds no bucket-level write; its only
write is `*.tflock`; the apply role trusts no `pull_request` subject; no
application repository can assume a Terraform role; `iam:CreateRole` requires
the boundary; `secretsmanager:GetSecretValue` and `iam:CreateUser` are denied.

Both critical assertions were mutation-tested — adding a `pull_request` subject
to the apply trust policy, and removing the boundary condition from
`iam:CreateRole` — and each turned the suite red.

checkov on this root: **0 failed, 144 passed** (was 7 failed).
