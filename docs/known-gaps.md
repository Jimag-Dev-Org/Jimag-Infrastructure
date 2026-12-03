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

### The browser cannot reach the API from the admin page

`NEXT_PUBLIC_*` variables are compiled into the JavaScript bundle at
`docker build` time, so no ConfigMap can set them at runtime. Server components
read `process.env` on the server and work correctly; the `use client` admin
upload page falls back to `http://localhost:3001/api` and fails in-cluster.

*Why accepted:* the fix lives in `car-website-frontend`, which is outside the
agreed scope for this pass. The Ingress `/api` route is still added — it is
correct and required — so this is one app-repo commit from working.

*Fix:* split server and client API base in `lib/api.ts`, and pass the public base
as a Docker build argument.

### Containers run as root

Both Dockerfiles omit a `USER` directive and ship devDependencies into the
runtime image.

*Why accepted:* same scope boundary. Phase 4 attempts `runAsNonRoot` via podSpec
`runAsUser: 1000` (the `node` user in `node:20-alpine`) and verifies it in kind.
If `next start` needs write access to `.next/cache`, it is documented rather than
forced.

*Fix:* non-root `USER`, Next.js `output: 'standalone'`, and a runtime stage
without devDependencies.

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

### `max_connections` is assumed, not read

`maxReplicaCount` is capped by the database connection pool. The calculation uses
~112 connections for `db.t3.micro`, derived from the RDS formula rather than read
from the live parameter group.

*Fix:* confirm on first apply and correct the ADR if it differs.

### Encryption uses AWS-managed keys, not customer-managed

SSM parameters, ECR repositories and Secrets Manager entries encrypt with
AWS-managed keys (`aws/ssm`, `aws/ecr`, `aws/secretsmanager`) rather than
customer-managed KMS keys. checkov flags this as `CKV_AWS_337` and `CKV_AWS_136`.

*Why accepted for now:* a CMK gives you rotation policy, key policy and CloudTrail
attribution on key use — all worth having. But it belongs in one coherent change:
a per-environment KMS module consumed by SSM, ECR, RDS and S3 together. Doing it
piecemeal in `live/dev/us-east-1`, which Phase 3 restructures wholesale, would be
throwaway work.

*Fix:* Phase 3, `modules/kms/`. Cost is roughly $1/month per key.

### S3 access logging is not enabled

The images bucket has no server access logging. checkov flags this as
`CKV_AWS_18`, skipped with a reason.

*Why accepted:* it needs a second bucket purely to hold logs, and an
image-serving bucket generates substantial volume. CloudTrail data events give
the same audit trail with better querying and no extra bucket.

*Fix:* enable CloudTrail data events on the bucket, or add a log bucket if a
compliance requirement appears.

## Not yet built

- `prod/us-east-1` and `prod/us-west-2` roots — Phase 3
- `docs/dr/strategy.md` and the first game day — Phase 3
- `docs/getting-started.md` — Phase 3
- `docs/infra-aws-architecture.md` describes a superseded single-cluster,
  multi-namespace design and contradicts the current direction. Phase 3 rewrites it.
