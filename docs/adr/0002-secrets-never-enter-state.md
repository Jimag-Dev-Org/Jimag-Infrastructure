# 2. Secrets never enter Terraform state

- **Status:** accepted
- **Date:** 2026-09-09

## Context

Terraform state records every attribute of every resource it manages, in
plaintext. There is no field-level encryption. `sensitive = true` hides a value
from CLI output and plan diffs; it does **not** encrypt it in state. Anything
Terraform learns, the state file knows.

Three places in this repository handed Terraform a secret it did not need.

**The database password was read and re-encoded.** `live/dev/us-east-1/main.tf`
took the password RDS had generated, decoded it, and wrote it into a second
secret:

```hcl
data "aws_secretsmanager_secret_version" "rds_master" {
  secret_id = module.db.db_instance_master_user_secret_arn
}

locals {
  rds_master  = jsondecode(data.aws_secretsmanager_secret_version.rds_master.secret_string)
  db_password = local.rds_master.password
}

resource "aws_secretsmanager_secret_version" "inventory_db_app" {
  secret_string = jsonencode({ password = local.db_password, ... })
}
```

`manage_master_user_password = true` exists precisely so Terraform never handles
the password. Reading it back defeated the feature. The password was then in the
state file, in the state bucket, and — because CI uploaded the binary plan as a
GitHub artifact on every pull request of a **public** repository — in a
downloadable build artifact.

**The ArgoCD repository token was a Terraform variable.** A `kubernetes_secret_v1`
carried a GitHub PAT from `var.argocd_gitops_pat`, which was declared
`sensitive = true` with `default = "git"`. Sensitive did not protect it, and the
default meant a missing token produced a broken Secret rather than a loud
failure.

**Grafana's admin password was a literal.** `monitoring.tf` contained
`adminPassword = "admin-dev-change-me"`, committed to a public repository.

## Options considered

**Encrypt state with a KMS-backed backend.** Reduces exposure at rest but not the
plan artifact, not `terraform show`, and not anyone with state read access. It
treats the symptom.

**Mark more things sensitive.** Does nothing. `sensitive` is an output-formatting
flag.

**Never let Terraform learn the value.** Chosen. Terraform provisions the
*container* for a secret and the *identity* permitted to read it. The value moves
from AWS to the cluster without passing through Terraform at all.

## Decision

**Terraform handles addresses and ARNs, never credentials.**

`live/dev/us-east-1/main.tf` now publishes only non-secret connection details to
SSM Parameter Store — host, port, database name, and the RDS instance ARN. The
secret-reading data source and the re-encoded secret are deleted.

**External Secrets reads the RDS-managed credential directly.** This creates a
naming problem: RDS names its managed secret `rds!db-<resource-id>`, which is not
knowable when authoring a static manifest. RDS does, however, tag that secret
with the DB instance ARN, and the instance identifier is deterministic
(`jimag-dev-inventory-db`). So the `ExternalSecret` locates it by tag:

```yaml
dataFrom:
  - find:
      tags:
        aws:rds:primaryDBInstanceArn: arn:aws:rds:...:db:jimag-dev-inventory-db
      sourceRef:
        storeRef: { name: aws-secretsmanager, kind: ClusterSecretStore }
```

`DATABASE_URL` is assembled in-cluster from both stores, with `urlquery` escaping
on the password.

**Connection parameters live in Parameter Store, not Secrets Manager.** A
hostname is not a secret. Separating them means the credential secret contains
only the credential, and a second `ClusterSecretStore` (`aws-parameterstore`)
serves the rest.

**The ArgoCD repository credential is removed entirely.** `Jimag-GitOps` is
public, so ArgoCD needs no token. This is an exception made so the work can be
read by reviewers — in any real organisation the repository would be private.
The production path is specified in full in
[Jimag-GitOps/docs/argocd-repository-access.md](../../../Jimag-GitOps/docs/argocd-repository-access.md):
a GitHub App installation token delivered by External Secrets, ranked against
deploy keys and PATs, with the order of operations for flipping the repo to
private. Whichever method is chosen, it must not return to Terraform.

**Grafana's password literal is removed.** Unset, the chart generates a random
password into a Secret — strictly better than a value in a public repository.
Phase 4 moves the release to GitOps and switches it to `admin.existingSecret`.

**The rule is enforced in IAM, not by convention.** ADR 0001's guardrail policy
denies `secretsmanager:GetSecretValue` to every CI role, with a `Deny` no `Allow`
can override. Reintroducing a secret-reading data source now fails at apply with
`AccessDenied` rather than silently working and quietly leaking.

## Consequences

- The ESO IRSA policy gains `secretsmanager:ListSecrets` on `*`. Required for tag
  resolution; it returns metadata only, never a value. The read itself is
  conditioned on the instance ARN tag.
- The GitOps manifest hardcodes the RDS instance ARN, which contains the account
  ID. Already accepted as low severity, and it should be parameterised through
  the ApplicationSet when prod is added.
- **Rotation now works end to end.** RDS rotates the master password every 7 days
  by default. Previously the rotated value diverged from the Terraform-written
  copy until the next apply — a scheduled outage nobody had scheduled. ESO's
  `refreshInterval: 1h` picks it up automatically.
- `var.argocd_gitops_pat` is deleted, so `TF_VAR_argocd_gitops_pat` and the
  `ARGO_GITOPS_PAT` GitHub secret are no longer needed.

## Verification

`kustomize build apps/inventory-svc/overlays/dev | kubeconform -strict` passes on
the rewritten `ExternalSecret`, and `envs/dev` renders 6/6 valid with the added
`ClusterSecretStore`.

`grep -rn "password\|secret_string" live/` returns no credential literal and no
secret-reading data source.

Phase 5 asserts in a live kind cluster that the ExternalSecret produces a
correctly escaped `DATABASE_URL`, using the ESO `fake` provider in place of AWS.
