# Known gaps

Things that are deliberately unfinished or knowingly imperfect. Each is a
decision with a reason, not an oversight — recorded here so that nobody has to
guess which is which.

Reviewed at the end of every phase.

## Accepted trade-offs

### Dev and prod use different ingress

Dev runs ingress-nginx with cert-manager and Let's Encrypt staging. Prod runs the
AWS Load Balancer Controller with ACM. Two code paths, and the prod ingress path
is first exercised in prod.

*Why accepted:* dev stays fully testable in a local kind cluster with no AWS
dependency, which is what makes the whole verification strategy possible. The ALB
path is covered by `terraform test` on the infrastructure side and by a
first-apply watch-list on the cluster side.

*What would change it:* moving dev to ALB as well, at the cost of ~$17/month and
losing local testability.

### The AWS account ID appears in GitOps manifests

Present in ECR image URLs, IRSA role annotations, and the RDS instance ARN that
the `ExternalSecret` tag filter matches on.

*Why accepted:* largely unavoidable in plain Kustomize, and low severity — an
account ID is an identifier, not a credential.

*What would change it:* parameterising through the ApplicationSet when prod is
added. It genuinely blocks multi-account portability, which matters for DR.

### Argo Rollouts ALB traffic weighting is unproven locally

Canary *logic* — steps, analysis, auto-abort, promotion — is proven in kind with
replica-based weighting. Actual ALB target-group weight shifting cannot be
exercised without an ALB.

*Why accepted:* there is no local substitute. The controller behaviour around it
is fully proven, so the unverified surface is one integration, not the feature.

*What would change it:* the first real prod apply. It is on the watch-list.

## Carried from scope decisions

### Metric history does not survive a cluster rebuild

Prometheus stores metrics on a 20Gi PVC with 15-day retention. Rebuild the
cluster and the history goes with it.

*Why accepted:* the alternative is AMP remote-write, which cannot run locally and
so would make SLO alerts unverifiable outside AWS. See
[GitOps ADR 0003](https://github.com/Jimag-Dev-Org/Jimag-GitOps/blob/main/docs/adr/0003-observability-stack.md).

*Fix:* add `remote_write` to an AMP workspace in production. The trigger is the
first post-incident review that needs metrics from before a rebuild.

## Pending measurement

### Autoscaling thresholds are not yet chosen

The KEDA RPS targets are placeholders. They are measured in Phase 5 by load
testing a single pod and finding the latency knee, then recorded in
[GitOps ADR 0002](https://github.com/Jimag-Dev-Org/Jimag-GitOps/blob/main/docs/adr/0002-autoscaling-signals.md).

A copied threshold is a guess wearing a uniform, so they stay blank until
measured.

### Interface endpoints use AWS's default policy

The S3 gateway endpoint is locked to this account's buckets. The 14 interface
endpoints in prod are not — anything in the VPC can call any account's STS, ECR
or KMS through them.

*Why accepted:* the obvious condition, `aws:PrincipalAccount`, is absent on
`sts:AssumeRoleWithWebIdentity` (unauthenticated by design, and what IRSA runs
on), and `ecr:GetAuthorizationToken` carries no resource account. A blanket
policy breaks pod identity and image pulls. Per-service policies need a live
cluster to prove.

*Fix:* write one policy per service and test it on the first prod apply,
starting with `kms` and `secretsmanager`, where the data is.

### `max_connections` is assumed, not read

`maxReplicaCount` is capped by the database connection pool. The calculation uses
~112 connections for `db.t3.micro`, derived from the RDS formula rather than read
from the live parameter group.

*Fix:* confirm on first apply and correct the ADR if it differs.

### S3 access logging is not enabled

The images bucket has no server access logging. checkov flags this as
`CKV_AWS_18`, skipped with a reason.

*Why accepted:* it needs a second bucket purely to hold logs, and an
image-serving bucket generates substantial volume. CloudTrail data events give
the same audit trail with better querying and no extra bucket.

*Fix:* enable CloudTrail data events on the bucket, or add a log bucket if a
compliance requirement appears.

## Not yet built

- The first DR game day. `docs/dr/strategy.md` exists; it has never been run.
- **VPC CNI prefix delegation.** A t3.medium holds 17 pods; with prefix
  delegation, 110. Until then dev runs three system nodes instead of two.
  Needs the nodes replaced, so it is its own change.
- **Teardown is manual.** The destroy workflow does not yet remove what
  Kubernetes created (Karpenter nodes, the ingress load balancer, EBS
  volumes). Follow [runbooks/dev-teardown.md](runbooks/dev-teardown.md) first.
  The next step is a pre-destroy job in the workflow.
- **EBS volumes use `aws/ebs`, not the environment CMK.** Moving to the CMK
  needs a key-policy grant for the EBS CSI role.
- **ArgoCD reads Jimag-GitOps anonymously**, which only works while it is
  public. For a private repository: a GitHub App with `contents: read`, its key
  in Secrets Manager, and External Secrets rendering it as an ArgoCD repository
  credential. No personal tokens, no credentials in Git or state.
- **ArgoCD's initial admin password is still in use.** Replace with SSO (Dex)
  and delete `argocd-initial-admin-secret`.
