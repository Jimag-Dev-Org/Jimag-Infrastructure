# Engineering notes

Problems hit while building this, what caused them, and why they were fixed the
way they were. Kept as they happen rather than reconstructed afterwards.

---

## Terraform

### `terraform init` failed before it reached `validate`

```
Failed to decode current backend config
  unsupported attribute "assume_role_duration_seconds"
```

The gitignored `.terraform/terraform.tfstate` caches the backend configuration
from the last real `init`. This one was written in January by an older Terraform
using a backend schema 1.15 no longer accepts. `-reconfigure` does not help,
because `-backend=false` short-circuits backend init before the flag applies.

**Fix:** the `validate` target deletes that one file and keeps the module and
provider cache. Remote state is untouched.

**Why that way:** a gate that only passes on a machine with the right stale cache
is worthless. The same trap hits CI the day it moves off Terraform 1.9.5.

### IAM policy documents showed `(known after apply)`

Policy documents that referenced `aws_iam_role.x.arn` or `aws_s3_bucket.y.arn`
could not be rendered at plan time, so tests could not assert on them and
`terraform plan` showed the entire policy JSON as `(known after apply)`.

**Fix:** derive the ARNs in `locals` from the account ID and the fixed resource
name, rather than reading them back off the resource.

**Why that way:** the test was the trigger, but the real benefit is that a pull
request now shows the actual IAM diff. `(known after apply)` on a policy document
is the difference between a reviewable IAM change and an unreviewable one.

### `expect_failures` reported "was expected to report an error but did not"

`nullable = false` with no default does not register the variable as a checkable
object, so `expect_failures = [var.x]` never fires.

**Fix:** add a real `validation` block.

**Why that way:** the validation turned out more valuable than the test. The KMS
one catches passing a key *ID* where an ARN is required — which ECR accepts and
then fails on at apply with an unhelpful message.

### `for` expression over a policy `Action` failed on type

```
The true and false result expressions must have consistent types.
The 'true' value is list of string, but the 'false' value is tuple.
```

`jsondecode` returns a bare string when a policy statement has one action and a
list when it has several. `can(tolist(x)) ? tolist(x) : [x]` produces
inconsistent types.

**Fix:** `flatten([x])`, which handles both.

---

## Terraform testing

### `mock_provider` made the tests assert on fixtures

With `mock_provider "aws" {}`, `aws_iam_policy_document` is stubbed like any
other data source and returns a mocked `json` attribute:

```
"assume_role_policy" contains an invalid JSON policy: not a JSON object
```

`aws_iam_policy_document` is computed client-side and needs no credentials at
all, so mocking it is pure loss — the tests would have been validating a fixture.

**Fix:** a real `aws` provider with dummy static credentials and
`skip_credentials_validation`, `skip_requesting_account_id`,
`skip_metadata_api_check`, plus `override_data` for the two data sources that
genuinely call AWS (`aws_caller_identity`, `aws_iam_openid_connect_provider`).

**Why that way:** the assertions then run against the real rendered policy JSON,
which is the only version worth asserting on.

### …but the EKS module then failed on generated values

The community EKS module calls `aws_caller_identity` internally and validates the
result:

```
"arn" (p9zlcs4x) is an invalid ARN: arn: invalid prefix
```

**Fix:** `override_module` to stub `module.eks` entirely, and assert instead on
what this repository owns — the inputs passed in and the SSM parameters published
out.

**Why that way:** unit-testing a wrapper should not re-test the module it wraps.
The EKS module has its own suite.

So the two techniques coexist deliberately: real-provider-with-dummy-credentials
where there is rendered policy to assert on, `mock_provider` + `override_module`
where there is not.

### Computed attributes cannot be asserted at plan time

Three separate instances:

| Attribute | Why it is unknown |
|---|---|
| RDS `db_name`, `username` on a replica | RDS populates them from the source instance |
| ACM `domain_validation_options` | Issued by ACM after the request |
| Any `arn` on a resource being created | Assigned by AWS |

**Fix:** assert on the local or variable that drives the behaviour, not on the
computed output. For the replica that means `local.is_replica == true` rather
than `db_name == null`.

**Why that way:** the test should express intent. Where nothing meaningful is
assertable — the ACM validation records are a `for_each` over a computed value —
the honest move was to assert what is knowable and note in a comment that the
wiring is covered by the apply, rather than write a test that looks like coverage
and is not.

---

## AWS behaviour

### ACM folds the primary domain into the SAN list

Asserting `length(subject_alternative_names) == length(var.subject_alternative_names)`
fails: ACM adds `domain_name` to the SAN list itself.

**Fix:** assert containment of each requested name instead of equality of counts.

### RDS names its managed secret unpredictably

`manage_master_user_password = true` is what keeps the password out of Terraform
state, but RDS names the resulting secret `rds!db-<resource-id>`. That cannot be
written into a static GitOps manifest.

**Fix:** the `ExternalSecret` locates it by the `aws:rds:primaryDBInstanceArn`
tag, which RDS sets and which *is* predictable, since the instance identifier is
`jimag-<env>-inventory-db`.

**Why that way:** the alternative — having Terraform read the secret and write it
somewhere predictable — is exactly the anti-pattern that put the password in
state to begin with.

### A read replica rejects what it inherits

A cross-region read replica inherits engine, credentials and database name from
its source. Setting `db_name` or `username` alongside `replicate_source_db` is
not redundant, it is rejected.

**Fix:** one `aws_db_instance` resource with those attributes made conditional on
`local.is_replica`.

**Why that way:** the same resource address in both modes means dev, prod and DR
keep calling identical roots, and only `terraform.tfvars` differs — which the
`make drift` check enforces.

---

## Security scanning

### Fixing one checkov finding activated a stricter one

Adding SSM parameters raised four `CKV2_AWS_34` findings (parameter not
encrypted). Switching them to `SecureString` cleared those and immediately raised
four `CKV_AWS_337` (not using a customer-managed key). The failure count was
unchanged at 14.

**Decision:** accept the new finding for the moment and record it in
`known-gaps.md`, because SSM, ECR and RDS all need CMKs and that belongs in one
coherent `modules/kms` change rather than piecemeal in a directory being
restructured anyway.

**Worth noting:** the count stayed the same while the posture genuinely improved.
Treating the number as the goal would have hidden that.

---

## Kubernetes and GitOps

### A duplicate YAML key silently discarded configuration

`values-argocd-dev.yaml` declared `server:` twice. The second occurrence won, so
`service.type: LoadBalancer` from the first was discarded with no error and no
warning.

**Fix:** generate the values with `yamlencode` from HCL, where a duplicate key
cannot be expressed.

### The cluster accepted manifests the API schema rejects

`kubeconform` found two defects the running cluster had not complained about:

```
Deployment frontend is invalid: at '/spec/template/spec/containers/0':
  additional properties 'httpGet', 'periodSeconds', 'failureThreshold',
  'timeoutSeconds' not allowed

Job inventory-db-seed is invalid: at '/metadata':
  additional properties 'metadata' not allowed
```

ArgoCD's client-side apply silently prunes unknown fields. The frontend had been
running with **no liveness probe at all** — a null `livenessProbe:` key with its
fields one indent level too shallow.

**Why it matters:** "it deployed successfully" is not the same as "the manifest is
correct". Schema validation belongs in CI, not in the cluster's tolerance.

### ArgoCD cannot enable its own ServiceMonitors at bootstrap

The `ServiceMonitor` CRD ships with kube-prometheus-stack, which ArgoCD itself
installs. Enabling `serviceMonitor.enabled` in the bootstrap values fails because
the CRD does not exist yet.

**Fix:** metrics endpoints on, ServiceMonitors off at bootstrap; the GitOps repo
enables them once the operator is running. A test asserts it.

### `kubernetes_manifest` needs the CRD at *plan* time

The root ArgoCD Application was a `kubernetes_manifest`, which requires the
`Application` CRD to exist when the plan is generated — impossible on a clean
build, since the plan is what installs it. This is the real reason the previous
design carried an `enable_argo_bootstrap` toggle and needed two applies.

**Fix:** deliver the root Application through the `argocd-apps` Helm chart
instead. The toggle is gone.

---

## Structure

### The drift guard immediately conflicted with a real requirement

`make drift` asserts every environment's layer roots are byte-identical. The very
next task — DR needing a read replica where primary needs a standalone instance —
looked like it required a different root for DR.

**Fix:** a `source_db_instance_arn` variable on the `data` module rather than a
divergent root.

**Why that way:** this is the rule working as intended. "If a difference cannot be
expressed as a variable, add a variable to the module" — the guard forced the
better design instead of allowing a quiet fork.

### `make validate` became too slow to run before a commit

Seventeen roots each running `terraform init` and downloading the same providers
took roughly ten minutes.

**Fix:** `TF_PLUGIN_CACHE_DIR`, so every root after the first reuses the download.

### checkov skips were silently ignored

Adding `# checkov:skip=...` comments above each resource had no effect —
`Skipped checks: 0`. Two rules, neither obvious:

1. The comment must sit **inside** the block body, not above it.
2. checkov flags the object that *contains* the policy, which for IAM is the
   `data "aws_iam_policy_document"`, not the `aws_iam_role_policy` resource that
   consumes its output.

**Fix:** move every skip inside the block, and onto the data source where the
finding names one.

**Worth noting:** a suppression that silently does nothing is worse than no
suppression, because the scan still fails and the comment makes it look handled.
The only way to know it worked is the `Skipped checks:` count, so that number is
worth reading rather than just the failure count.

### Where the skips ended up, and why

39 skipped, and each one is a sentence that can be argued with:

| Rule | Object | Reason |
|---|---|---|
| `CKV_AWS_356/111/109` | KMS key policy | A key policy is attached to one key; `Resource "*"` means that key. No narrower form exists. |
| `CKV_AWS_356/111/109` | ALB controller policy | `Describe*` runs before any ARN exists. Mutating statements are region-confined. |
| `CKV_AWS_356` | External Secrets policy | `ListSecrets` takes no ARN and returns metadata only. |
| `CKV_AWS_157/293` | RDS | Both are variables, `true` by default and in production. Dev sets them false. |
| `CKV2_AWS_62`, `CKV_AWS_18` | Images bucket | No event consumer exists; access logging needs a second bucket and CloudTrail data events serve the same purpose. |
| `CKV_TF_1` | EKS module | Registry modules pin by version and lockfile; commit hashes apply to Git sources. |
| `CKV_AWS_338` | Flow logs | Retention is per-environment; a one-year floor is a compliance default this platform has no requirement for. |
| `CKV2_AWS_34` | Bootstrap and global parameters | IAM ARNs, a hosted zone ID and a domain name are identifiers, not credentials — and no CMK exists at those scopes. |

What was **fixed** rather than skipped: SSM parameters switched to `SecureString`
with the environment CMK, the VPC flow log group encrypted, and RDS enhanced
monitoring enabled with its service role.

The test is whether the reason would survive review. "Not needed for dev" would
not. "A key policy is attached to one key, so `Resource "*"` means that key" is a
fact someone can check.

### A layered environment cannot be planned from scratch

CI ran `terraform plan` across all five layers of a fresh environment and failed
on `data` with a parameter-not-found error. The cause is the layering itself:
`data` reads `/jimag-dev/kms/key-arn`, which `network` publishes at apply time.
Until `network` has been applied, that parameter does not exist, so `data` cannot
even be planned.

This is inherent to layered roots with SSM plumbing, not a bug. Remote state
would behave the same way.

**Fix:** the plan job checks whether a layer has a state object in S3 and emits
`::notice::<layer> has no state yet — skipping plan` instead of failing.

**Why that way:** the alternative — failing the whole pipeline — makes a first
apply impossible through CI, and swallowing the error would hide genuine
failures. Reporting "not yet applied" distinguishes the two.

**Trade-off accepted:** a pull request that changes an unapplied layer gets no
plan output for it. At three environments that is visible and rare; it is one of
the costs listed in ADR 0004.

### A templated ApplicationSet cannot be schema-validated

Platform add-ons were first written as one ApplicationSet per environment with a
Go-templated `{{- range .params }}` block. `kubeconform` rejected the file:

```
error converting YAML to JSON: yaml: line 123: did not find expected node content
```

Correctly so. A template with block-level control flow is not valid YAML until
ArgoCD renders it, so no schema validator can read it. Scalar substitutions like
`'{{ .name }}'` are fine — they parse as strings — but `range` and `if` at block
level are not.

**Fix:** explicit `Application` files per add-on per environment.

**Why that way:** the add-ons are not actually uniform — dev has ingress-nginx
and cert-manager, prod has the ALB controller, and three need different IRSA
ARNs. ApplicationSet earns its place where N things are genuinely identical,
which is true of the two workloads and not of the platform. Fifteen explicit
files that CI can validate beat two templated ones it cannot.

### Helm's `--set` escaping collides with YAML escaping

An IRSA annotation passed as a Helm parameter has to escape the dots, or Helm
reads them as path separators:

```
serviceAccount.annotations.eks\.amazonaws\.com/role-arn
```

In a double-quoted YAML scalar that fails with `found unknown escape character`,
because YAML processes `\.` itself.

**Fix:** single-quoted YAML scalars, which pass backslashes through literally.

Two escaping layers stacked on each other, and the error message names neither.

## GitOps

### A manifest can exist in Git and never be applied

`platform/karpenter.yaml` was written but not listed in the environment's
`kustomization.yaml`. The file looked correct, `kustomize build` succeeded,
kubeconform passed — and the Application simply never existed in the cluster.
Nothing reports this.

**Fix:** `make orphans`, which flags two variants — a manifest no kustomization
lists, and a Helm `values.yaml` no Application references in `valueFiles`.
Mutation-tested.

**Why it matters:** the failure is silent and delayed. You find out when
something that depended on the missing component fails for an unrelated-looking
reason.

### Invented a field that does not exist, and the schema caught it

The canary AnalysisTemplate used `failOnError: true`, which is not an Argo
Rollouts field:

```
additional properties 'failOnError' not allowed
```

The real mechanism is `consecutiveErrorLimit`, and getting there changed the
design. A Prometheus query returning *no data* is an error, not a pass — so a
canary receiving zero traffic would otherwise sail through every check and be
promoted on no evidence.

That also meant removing a `clamp_min` from the denominator. Guarding against
divide-by-zero looked prudent, but it converts "no traffic" into a passing `0/1`
instead of the empty result that correctly registers as an error.

**Worth noting:** kubeconform caught a field name, and chasing the correct field
exposed a logic bug the schema could never have found. Schema validation earning
more than its keep.

### Kustomize will not reference a file outside its root

```
security; file '.../projects/platform.yaml' is not in or below '.../envs/dev'
```

Directories outside the root are valid bases; individual files are not. Fixed by
giving `projects/` its own `kustomization.yaml` and referencing the directory.

### A Component with only patches cannot be built alone

`components/high-availability` carries patches and no `resources`, so
`kustomize build` on it fails with nothing to accumulate. Correct behaviour — a
Component is meant to be included, not rendered — but the Makefile was treating
every directory with a `kustomization.yaml` as a build target. Components are now
excluded and validated through the overlays that include them.

## Autoscaling

### The service is CPU-bound, and I had assumed the opposite

ADR 0002 originally argued for RPS over CPU on the grounds that `inventory-svc`
is I/O bound — it awaits Prisma and S3, so latency should degrade before CPU
does. Load testing the real image against 5000 rows disproved it.

Under load the container sat at **104% of its 1 CPU** while Postgres used 30–55%.
Node is single-threaded, and Prisma deserialisation plus serialising 3.4KB JSON
responses is CPU work, not waiting. Capacity scales almost linearly with CPU:
33 rps at 0.5, 86 at 1.0, 176 at 2.0.

I also had the wrong first hypothesis about the plateau. Throughput flattened
from concurrency 5 while latency rose linearly, which looked like connection-pool
queuing — but raising `connection_limit` from 5 to 20 changed nothing
(88 → 96 → 91 rps, inside noise).

**What changed:** the decision stayed (RPS primary, CPU floor) but for a
different and better reason — RPS is the unit the SLO is written in, so the
trigger and the error budget are measured the same way. The ADR now says that
instead of the claim that was wrong.

### The CPU request was undersized by 10x, which would have broken the autoscaler

`requests.cpu` was `100m`. Measured usage under load is ~1000m.

HPA computes CPU utilisation against the **request**, so that reads as 1000%
utilisation. A CPU trigger at 80% would have been permanently exceeded and KEDA
would have held the deployment at `maxReplicaCount` at all times, regardless of
traffic.

It would have looked like the autoscaler was working. Nothing errors.

**Fix:** `requests.cpu: 1` — what p95 ≤ 300ms actually costs at ~100 rps — with
the RPS threshold at 70 (70% of measured capacity) and the CPU floor at 80% of a
now-honest request, so CPU only overtakes RPS when CPU rises without traffic.

**The general lesson:** a resource request is not a guess about size, it is the
denominator of every utilisation-based scaling decision. Getting it wrong
silently breaks autoscaling in a way that looks like it is working.

## Application changes

### Next.js 14.2 cannot instrument requests the obvious two ways

`/metrics` on the frontend needed a request counter. Neither standard approach
works on this version:

- **Middleware** runs on the Edge runtime in 14.2. `prom-client` uses Node APIs
  that do not exist there. (`nodeMiddleware` arrived in 15.2.)
- **`instrumentation.ts`** runs once at startup, not per request, and in 14.2
  still needs `experimental.instrumentationHook`.

**Fix:** explicit instrumentation at the render boundary — `lib/metrics.ts`
exports an `observed(route, fn)` wrapper that each server component uses around
its data fetch.

Verified rather than assumed: 12 requests to `/` and 5 to `/cars/:id` produced
exactly those counts, with metric names and labels identical to inventory-svc, so
one AnalysisTemplate and one set of SLO rules cover both services.

**Caveat recorded in the code:** this measures server render time, not the
browser's view, and a framework-level 500 that never reaches a page component is
not counted. Good enough for canary analysis, which looks for a version that got
suddenly worse.

**Also:** `prom-client` throws if a metric name is registered twice, and Next.js
re-evaluates modules on hot reload. The registry hangs off `globalThis` so it is
a genuine per-process singleton.

### A production-only install would have broken the migration hook

Hardening the inventory-svc image meant `npm ci --omit=dev` in the runtime stage.
That silently removes `prisma` — which was a devDependency, and which the ArgoCD
PreSync hook runs *inside this image* on every sync as `prisma migrate deploy`.

The image would have built fine, started fine, served traffic fine, and failed
the first time a migration ran.

**Fix:** `prisma` moved to `dependencies`, because the CLI genuinely is a runtime
dependency here. Verified by running `prisma migrate deploy` inside the final
image against a real database.

**The general shape:** "devDependency" means "not needed at runtime", and a
sidecar job running in the same image quietly breaks that assumption.

### Image sizes, before and after

| | before | after |
|---|---|---|
| frontend | 156MB | 149MB, non-root, read-only root fs |
| inventory-svc | 542MB | 457MB, non-root, read-only root fs |

The frontend moved to `output: 'standalone'`, which emits a self-contained server
with only the modules actually imported, so the runtime image needs no npm and no
devDependencies. Both now run as uid 1000 with a read-only root filesystem —
verified running, not just configured.

## Content delivery

### Hardening the bucket broke image serving, and I did not notice

The data module sets all four S3 public-access blocks to `true`. The original
configuration deliberately had `block_public_policy = false` and
`restrict_public_buckets = false`, because the application builds image URLs as:

```
https://jimag-dev-car-images.s3.us-east-1.amazonaws.com/<key>
```

Those now return **403**. The change was correct in isolation and broke a
consumer nobody re-checked.

**Fix:** CloudFront with Origin Access Control. The bucket stays fully private
and the distribution reads through a signed origin request, so the images are
reachable without reopening anything.

**Two things this exposed:**

*Origin Access Identity would not have worked.* OAI cannot sign SigV4, so it
cannot read SSE-KMS encrypted objects — and these are. OAC is not merely the
newer option here, it is the only one compatible with the encryption already in
place.

*A bucket has exactly one policy.* The data module already writes one to enforce
TLS. Adding a second `aws_s3_bucket_policy` for CloudFront would silently
overwrite it rather than merge — no error, TLS enforcement just gone. The
CloudFront statement is merged into the existing document via
`source_policy_documents` instead.

**The lesson worth keeping:** a security change is not finished when the resource
is hardened. It is finished when every consumer of that resource has been
re-tested. "Blocked public access" and "images still load" are two separate
claims.

### OAC fixed the bucket policy, then the key said no

With OAC in place, images would still have returned 403. The bucket policy
allowed the distribution, but the objects are SSE-KMS and the key policy only
let S3 use the key on behalf of principals in this account (`kms:ViaService`).
CloudFront calls KMS as its own service principal, which that statement doesn't
cover. Bucket says yes, key says no — and the error doesn't tell you which one.

Fix: a `kms:Decrypt`-only statement for `cloudfront.amazonaws.com`, behind
`allow_cloudfront_decrypt`, scoped by `aws:SourceAccount` and a
`distribution/*` ARN pattern. Not one distribution ARN: the key is created in
the network layer, long before the CDN exists, and pinning it would make the key
depend on the CDN. The bucket policy pins the distribution; the two together are
the control. The CDN module's unused `kms_key_arn` input went with it.

## Networking

### Locking the S3 endpoint down nearly broke every image pull

An S3 gateway endpoint with no policy lets a compromised pod copy the database
dump to an attacker's bucket, and it looks like normal S3 traffic. So the
endpoint now allows only buckets where `aws:ResourceAccount` is this account.

The catch: ECR stores image layers in an AWS-owned bucket
(`prod-<region>-starport-layer-bucket`). Block it and pulls fail with a layer
download error that looks nothing like a policy denial. Same for the Amazon
Linux package repos. Both are allowed explicitly, `s3:GetObject` only, and a
test asserts the ECR bucket stays in the policy.

The same idea doesn't work for interface endpoints. `aws:PrincipalAccount` is
missing on `sts:AssumeRoleWithWebIdentity`, so a blanket policy breaks IRSA.
Left at the default and recorded in known-gaps.

## Cost controls

### Prod could never have been applied from CI

Found while adding a `global` target to the pipeline. The workflow applies prod
under the GitHub Environments `prod-us-east-1` and `prod-us-west-2`, but the
apply role's trust policy only allowed `dev` and `prod`. The OIDC subject
carries the Environment name verbatim, so STS would have refused every prod run
with `Not authorized to perform sts:AssumeRoleWithWebIdentity`. Nobody had
noticed because prod had never been applied.

Fix: the trust list now matches the workflow choices, and a test reads the
workflow YAML and fails if the two ever differ. Two names in two files that must
agree is exactly the kind of thing a test should own, not a reviewer's memory.

That test failed the first time with `The given key does not identify an
element`. `yamldecode` follows YAML 1.1, where a bare `on:` key is the boolean
`true`, so the workflow's trigger block lives under `"true"`. It's the same
quirk that turns the country code `NO` into `false`.

### Budgets are alarms, not brakes

Budget alerts sit in the `global` root, applied before any environment. The
forecast alert is what catches a forgotten prod, not the actual-spend ones:
billing lags by hours, but two idle days move the month's forecast right away.
The real brake is Karpenter's `limits.cpu`, cut from 200 to 16. That caps node
spend at roughly $0.75/hour and leaves extra pods Pending instead of billed.

## v0.1.0 hardening (December 2026)

Before the first real deploy I reviewed every repo instead of shipping what
"worked". These are the things that went wrong along the way.

### The audit: Node 20 was already end of life

Node 20 went EOL in April 2026, so both images were running a runtime with no
security patches. `npm audit` on the backend found 41 vulnerabilities, 2 of
them critical (`proxy-addr`, `fast-xml-parser`), mostly via NestJS 10 and
Express 4. The frontend was on Next.js 14 with a critical CVE. Nothing was
broken, which is exactly why nobody had looked.

Upgraded to Node 24, NestJS 12, Prisma 7. Backend audit: 41 -> 0.

### NestJS 12 would not install

`npm install` failed with `ERESOLVE` twice. First the old NestJS 10 dev
packages conflicted with the new core, so I rewrote the versions and
regenerated the lockfile rather than forcing it. Then
`peer typescript@"^6.0.0" from @nestjs/schematics@12`: Nest 12 needs
TypeScript 6. I didn't use `--legacy-peer-deps`, because that just hides
the conflict until runtime.

One transitive package was still flagged: Prisma pins `effect@3.20`
(ReDoS, GHSA-7589-6fvf-x4pw). `npm audit fix` wanted to *downgrade* Prisma
to 6.12. An `overrides` entry to the patched 3.22.x is the smaller change.

### npm 11 blocked install scripts

After the upgrade, npm refused to run postinstall scripts until each package
was approved. Prisma, its engines, SWC and esbuild need theirs. `@scarf/scarf`
is an install-time usage tracker, so it's denied. The approvals live in
`package.json` under `allowScripts`, so they're reviewed in PRs like any
other dependency change. This is the defence against the `postinstall`
supply-chain attacks of the last few years.

### Anyone on the internet could edit or delete any car

`POST/PATCH/DELETE /api/cars` and the upload URL had no auth at all. Login
(Cognito) is planned for v0.2.0, so for now prod is read-only: a guard
returns **403 Forbidden** unless `WRITES_ENABLED=true`, which only dev sets.
The 403 in the container test is that guard working, not a failure.

Why not ship and add auth later? Because "temporarily unauthenticated" in
prod is how real breaches happen. Read-only until auth exists costs nothing.

### The upload URL accepted SVG and any size

The presign route allowed any `image/*` type, SVG included, which can carry
script. It also used a presigned **PUT**, and a PUT signature can't limit
file size. The client also chose part of the S3 key, and `addImage` would
attach any key, including another listing's photo.

Now it's a presigned **POST** with a policy S3 enforces itself: JPEG, PNG,
WebP or AVIF only, 1 byte to 10MB, and the server picks the key under
`cars/<id>/`. Registering a photo checks the prefix and does a `HeadObject`,
so the file must really exist. It also dropped the `ServerSideEncryption:
AES256` header, which contradicted the bucket's KMS default.

### Error logs said every failed request returned 200

Found while upgrading inventory-svc to NestJS 12. The logging interceptor read
`res.statusCode` inside the error path, but Nest's exception filter sets the
status *after* interceptors run. So a 404 or 500 was logged as
`"statusCode":200`. Any log-based alert on 5xx would never have fired. The
metrics interceptor was right because it reads `err.getStatus()`. The fix uses
the error's own status, and a test now asserts on real 4xx responses.

### Prisma 7 refused to build the image without a database

`prisma generate` in the Dockerfile failed with
`PrismaConfigEnvError: Cannot resolve environment variable: DATABASE_URL`.
Prisma 7 moved the URL into `prisma.config.ts`, and its `env()` helper throws
when the variable is unset, even for commands that never connect. Image builds
have no database by design, so the config reads `process.env` directly and
leaves `migrate deploy` to fail loudly at run time instead.

### The app image was 573MB, mostly a CLI it never runs

The Prisma 7 CLI pulls in Studio, an embedded Postgres and TypeScript, about
200MB the app never touches, all of it CVE scan surface. Migrations now get
their own image (`--target migrate`) from the same commit and version tag.

Moving `prisma` to devDependencies changed nothing: still 573MB. `@prisma/client`
declares `prisma` and `typescript` as optional peers, so the lockfile marks
them `devOptional`, and `npm ci --omit=dev` keeps devOptional packages. It took
`--omit=optional` to drop them. Prisma also ships a query compiler for five
databases; pruning all but PostgreSQL took the app image to 263MB, roughly the
160MB Node base plus the app. The container test against a real Postgres is
what proves the prune didn't remove something the client loads.

### 25GB of Terraform providers filled the disk

The Docker build died with `input/output error` from BuildKit. The real cause
was a full disk: every root and module had its own `.terraform` with a full
copy of the AWS provider (~800MB each, 25GB total). Fix: `TF_PLUGIN_CACHE_DIR`
so every root shares one copy, and the per-module `.terraform` folders (created
by running `init` inside modules) aren't needed at all.

### I missed patching the migration image's OS

Trivy on the new images: app 0 HIGH/CRITICAL, migration image 7. I'd put
`apk upgrade` in the app stage and forgotten it in the migrate stage, which
I added later. A scanner catching your own copy-paste gap is the argument for
making Trivy block the pipeline instead of just reporting.

### A 404 would have paged someone

Once Nest's logs were JSON, the first test request (an unknown car) logged
`"level":"error"`. Every 404 and validation failure would count toward an
error-rate alert. Now 4xx logs at `warn` and only 5xx at `error`. Same
reasoning as the SLO: errors are the server's fault, not the caller's.


### Car photos would never have shown on the home page

The list page built each cover URL itself, on the server, using
`NEXT_PUBLIC_API_BASE`. In the prod image that's `/api`, a relative path. A
browser resolves that against the site, but the server has no site to resolve
it against, so the fetch failed. The `catch` returned `null`, and every car
rendered without a photo. No error, no log line.

It was also an N+1: one extra API call per car on every page view, even
though the list response already included `primaryImageUrl`. The page now uses
that field: zero extra calls, and the URL comes from the API, which knows the
CDN. Lesson: a `catch { return null }` around a fetch hides exactly this kind
of bug.

### `NEXT_PUBLIC_*` broke "build once, deploy everywhere"

Next.js copies `NEXT_PUBLIC_*` values into the JavaScript bundle at `docker
build` time. The image base URL and site name were build args, so the dev
image and the prod image were different builds. You couldn't promote the one
you'd tested. Everything is now runtime env read on the server (the CSP image
origin, the internal API URL, the admin flag), and the browser only ever calls
the same-origin `/api`.

### The CSP and React's inline styles

The strict CSP (per-request nonce, `strict-dynamic`) would also have blocked
the `style="..."` attributes React renders from `style={{}}`, so the layout
would break. I allowed `style-src-attr 'unsafe-inline'` only, not inline
`<style>` or scripts. Style attributes can't execute code. Moving every style
into CSS files would remove even that, but it's a UI refactor for later.

The linter also wanted `next/image` instead of `<img>`. I turned that rule off
deliberately: photos come from CloudFront, and the Next.js optimiser would pull
every image back through the app server.

### Exit code 143 looked like a crash

`docker stop` on the frontend returned exit 143 (128 + SIGTERM), while the API
exits 0. It looked like Next.js was being killed mid-request. Instead of
trusting the docs or my guess, I tested it: paused the API so a page request
hung, sent SIGTERM to the frontend, then unpaused. The in-flight request
finished with 200, new connections were refused during the drain, and only
then did it exit with 143. So it drains properly. 143 is just how it reports
the signal, and Kubernetes treats it as a normal stop.

### The old promote job shipped an image nobody had scanned

`ci.yaml` built and Trivy-scanned an image, then threw it away.
`promote-dev.yaml` built a *second* image and pushed that one. So what ran in
the cluster was never the thing that was scanned, and Trivy was report-only
anyway. It had two more bugs. The optional `git_sha` input never checked that
commit out, so it built HEAD and labelled it with whatever SHA you typed. And
the input went straight into a `run:` script as `${{ inputs.git_sha }}`, which
is shell injection for anyone who can trigger the workflow.

Replaced by one pipeline: the image that's scanned is the image that's
pushed, signed, deployed to dev, and later tagged for prod by digest.

### The image registry would have been destroyed with the lab

ECR repos were created inside each environment's data layer
(`jimag-dev-inventory-svc`). The cost plan is apply, test, destroy, and every
destroy of dev would also delete the registry and every image in it, release
history included. Separate per-environment repos also make "build once,
promote" impossible without copying images between them. The registry is
account-wide and long-lived, so it moves to the `global` root with one repo
per image.

### Branches are not environments

The app repos ran `develop` -> `main`, with dev built from develop. A release
merged to main, and the natural next step was to build main, which is a
different artifact from what dev tested. We switched to trunk-based: `main`
only, every merge builds once, and environments are GitOps overlays that point
at digests. dev and prod still exist. They're just not branches.

### My SBOM step would have failed on its first real run

The signing step generated the SBOM by pointing the Trivy *container* at the
ECR image. That container has no AWS credentials, so it can't pull from
ECR. I caught it rereading the workflow, before it ever ran. The SBOM now comes
from the local copy that was just scanned, which is the same image.

Also seen while testing the smoke step locally: `"local/$APP:ci"` became
`local/car-website-frontendi`. In zsh, `:c` after a variable is a modifier.
GitHub runners use bash, so the workflow is fine, but it's a good reason
to write `${APP}` in anything that might be pasted into a terminal.

### Open question for the first real run: signatures vs immutable tags

The repos use `IMMUTABLE` tags. Older cosign stores signatures as tags
(`sha256-<digest>.sig`), and adding a second attestation rewrites a tag,
which immutability forbids. Cosign 3 should use the OCI referrers API, which
ECR supports, but I haven't verified that against ECR yet. If it fails, the
fix is an ECR immutability exclusion filter for `sha256-*` tags only.

### The CDN module existed but nothing used it

Wiring the prod image URL to CloudFront, I went looking for the
distribution's domain and found the `cdn` module wasn't called by any
environment. The KMS key already allowed CloudFront to decrypt, and the
bucket policy had an OAC branch waiting for a distribution ARN. But the
bucket is private, so every photo URL in every environment would have
returned 403. The pieces were reviewed one at a time and never assembled.

Now each data root creates a certificate, the distribution at
`images.<env>.jimagcars.com`, and the DNS alias, and passes the ARN into the
bucket policy. Prod in us-west-2 has the same files with the CDN switched
off, because the drift guard (next note) requires identical roots.

### The drift guard caught me skipping a region

I added the CDN to the dev and prod us-east-1 data roots and left us-west-2
alone, since it doesn't serve photos. `make check` failed with
`DRIFT environments/prod/us-west-2/data/main.tf differs from
environments/dev/us-east-1/data/main.tf`. That's the point of the guard:
environment roots must be identical code and differ only in tfvars, or a
region silently falls behind. The fix was to copy the same files and leave
`images_domain_name` unset there.

### CI pushed to repos that didn't exist

The GitOps overlays pointed at `jimag-inventory-svc`, but the pipeline I'd
written pushed to `$REGISTRY/inventory-svc`. The ECR push role is scoped to
`jimag-*`, so the first push would have failed with AccessDenied. Writing the
overlays is what exposed it. The pipeline now has one `REPO_PREFIX`.

### My script deleted every ConfigMap's metadata

To rewrite the four environment ConfigMaps I cut each file at `data:` and
replaced what followed. The first `data:` was inside a header comment, so
I deleted `metadata.name` too. `kustomize build` failed with
`missing metadata.name in object {{v1 ConfigMap}}`. I restored the files
from git and matched `\ndata:\n` instead. It's also a good argument for
running `make validate` after every manifest edit, not just at the end.

### The seed job would have wiped dev on every sync

The dev seed ran `prisma/seed.ts`, which starts with
`prisma.car.deleteMany()`. As a PostSync hook it ran after *every* ArgoCD
sync, so any listing added in dev disappeared on the next deploy. It also
needed `npx tsx`, which no image has anymore. It's now `prisma/seed.sql`
with `ON CONFLICT (vin) DO NOTHING`, run by the migration image. Run twice
against Postgres 17, it left the same 3 rows.

### CI could never have created a KMS key

Checking that the apply role could create the new CloudFront distribution, I
found it had no `cloudfront:*` at all, and no `kms:CreateKey` either. The
network layer creates a KMS key for every environment, so a CI apply of any
environment would have failed at its first layer with AccessDenied. Every
environment that ever existed had been applied locally, with an admin user.
The pipeline looked complete and had never once done its job end to end.

The new permission is a separate managed policy, because the role's inline
policies are close to IAM's 10,240-character limit. `CreateKey` is only
allowed when the request tags the key `Project=jimag-autos`, and key
management only touches keys carrying that tag. A new `terraform test` asserts
both conditions.

### `make check` said PASSED while the security scan never ran

checkov wasn't installed on my machine. The Makefile ran
`checkov ... | tail -60`, so the pipeline's exit code was `tail`'s, which is
0. `bash: checkov: command not found` scrolled past and `make check PASSED`
printed at the bottom. I only noticed because I ran the scan by hand to look
at the new IAM policy.

Running it for real (pinned 3.3.11, the CI version, via Docker) found 12
failures. Some were mine: the new ECR KMS key had no explicit key policy, and
the CDN's HSTS lacked `preload`. Others were older and had never been seen:
the budgets policy, Karpenter's Describe calls, workload log retention. Each
is now either fixed or skipped with a one-line reason next to the resource.
The CloudFront WAF skip says plainly that it's the next milestone.

The Makefile now uses `set -o pipefail`, falls back to the pinned Docker
image, and fails if neither runs. A check that can't run must not pass.

### The safer CI roles had been written but never applied

Before re-applying the bootstrap, the plan said `21 to add, 0 to change,
3 to destroy`. AWS still had the original single `github_terraform` role
with `iam:*`, `ec2:*`, `s3:*` and `kms:*`. The three-role split (read-only
plan, Environment-gated apply, push-only ECR) had existed in code for weeks,
but only in code. Reviewing a plan instead of trusting the repo is how you find
the gap between what's written and what's running. Applied 2026-12-06; a
second plan reports no changes.

### A trailing colon in an Environment name

While creating the GitHub Environments by hand, one was saved as
`prod-us-east-1:`. A read-only check of the repo settings via the API, run
before any deploy, caught it. Left in place, the first prod apply would have
presented `environment:prod-us-east-1:` in its OIDC token. The apply role
trusts exact subjects, so STS would refuse with a generic AssumeRole error
that doesn't name the mismatch. Manually created settings drift the same way
code does. The fix is to verify them programmatically before relying on them,
and in time to manage the Environments with Terraform's GitHub provider.

## First apply to AWS (December 2026)

Each layer applied for the first time surfaced something no local check could.
`validate` and `terraform test` prove the code is well formed; only a real
account proves that AWS, IAM and the provider agree with it.

### A pull request that never ran its checks

PR #50 showed no checks at all, not even queued ones, so it could not be
merged. The workflow's path filter matched the changed files and Actions was
enabled. No check suite existed for the commit: GitHub had dropped the
`pull_request` event. Closing and reopening the PR sent a new event and the
run started in seconds.

**Lesson:** a missing run and a failed run are different problems. A failed
run points at the code; a run that never exists points at the event.

### Cost anomaly monitor: "Limit exceeded"

```
CreateAnomalyMonitor: Limit exceeded on dimensional spend monitor creation
```

An account gets one AWS-services anomaly monitor, and AWS had already created a
default one. The budgets module now takes `existing_anomaly_monitor_arn` and
manages only the subscription when one exists.

A related misunderstanding: Budgets and Cost Anomaly email subscribers get no
confirmation email. Only SNS email subscriptions do. Silence after the apply
was correct, and the recipients were verified with the CLI instead.

### Encrypted log groups: "KMS key does not exist or is not allowed"

The key policy listed `logs.<region>.amazonaws.com` under `kms:ViaService`.
CloudWatch Logs doesn't use the key through a caller; it calls KMS as its own
service principal. The key now has an explicit statement for that principal,
limited by the `aws:logs:arn` encryption context to this account's log groups.
CloudWatch alarms publishing to the encrypted SNS topic are the same case and
got the same treatment, which would otherwise have dropped alarm emails
without any error.

### The permissions boundary refusing our own roles

```
not authorized to perform: iam:CreateRole on ... role/jimag-dev-vpc-flow-logs
```

The apply role may only create roles that carry the workload permissions
boundary. That is the control that stops "can create a role" from meaning
"can create an admin". The flow-logs role was created without it, so IAM
refused. This was the guardrail working, not a missing permission.

After fixing flow logs, every `aws_iam_role` in the modules was checked.
`rds_monitoring` and the S3 replication role had the same gap. Both now carry
the boundary, and the boundary gained exactly what those two AWS service roles
need (RDS OS-metrics logs, S3 replication actions).

**Lesson:** when one instance of a class of bug appears, search for the class.

### SNS was never granted

The apply role had no SNS permissions, so the alarm topic could not be
created. Added, scoped to `jimag-*` topics. Bootstrap changes are applied
locally by an administrator: CI cannot widen its own permissions.

### Plan-time values in the data layer

```
Sensitive values ... cannot be used as for_each arguments
The "count" value depends on resource attributes that cannot be determined until apply
```

- The VPC CIDR came from a `SecureString` parameter, so Terraform treated it as
  secret and refused to key resources on it. A VPC range is not a secret; it is
  unwrapped with `nonsensitive()`.
- The CloudFront bucket grant counted on the distribution ARN, which does not
  exist until the distribution is created. A boolean derived from
  `images_domain_name`, known at plan time, now decides it.

From here on, each layer is planned locally against the real account before
pushing, which surfaced the `rds_monitoring` problem before CI did.

### Postgres "Cannot find version 16.10"

AWS retires RDS minor versions. The module pinned an exact minor, which was
always going to break, and it also contradicted `auto_minor_version_upgrade =
true`: AWS would patch the minor and the next apply would try to undo it.

**Fix:** pin the major version only (`"17"`, enforced by a validation rule)
and let AWS apply minor patches in the maintenance window. Major upgrades stay
deliberate because they change the variable. 17 matches the version the
inventory service is tested against.

### A guardrail that also blocked reading

```
not authorized to perform: iam:GetRole on resource: role jimag-gha-tf-apply
with an explicit deny in an identity-based policy: jimag-ci-guardrails
```

`DenySelfModification` denied `iam:*` on the CI roles, which included reading
them. The EKS module calls `iam:GetRole` on the current session to give the
cluster creator admin access. The deny now lists write actions only. An
explicit Deny can't be overridden by any Allow, so it has to be exactly as
wide as the risk and no wider.

### One boundary was not enough

The EKS cluster role, node role and Karpenter roles were given the workload
boundary, which allows S3, secrets and logs. A plan cannot show this, but
under it the VPC CNI could not attach network interfaces (nodes never Ready)
and Karpenter could not call `RunInstances` or create instance profiles. The
apply would have gone green and the cluster would have had no usable nodes.

**Fix:** a second boundary, `jimag-platform-boundary`, for roles that run the
platform: compute and networking allowed, IAM still denied apart from the
instance profiles Karpenter manages and `PassRole` on `jimag-*` roles.
`iam:CreateRole` accepts either boundary and nothing else.

**Lesson:** a green plan says the API calls are valid, not that the result
works. For IAM, ask what each role does at runtime.

### The EKS module made its own KMS key

```
not authorized to perform: kms:CreateAlias on resource: alias/eks/jimag-dev-eks
```

`encryption_config.provider_key_arn` was set to the environment key, but the
EKS module (v21) also defaults to `create_kms_key = true`, and created and
used its own key. The alias it tried to create was outside the `jimag-*`
namespace the apply role may touch. The cluster came up encrypted with the
module's key, not ours.

**Fix:** `create_kms_key = false`. EKS cannot change a cluster's secrets
encryption key after creation, so the existing dev cluster (no nodes, no
workloads yet) was replaced once with `terraform apply -replace`.

**Lesson:** read a community module's defaults, not just the inputs you set.
Setting the key you want does not stop it creating one you don't.

### More names and services outside the apply role

- The managed node group role defaulted to `default-eks-node-group-*`,
  outside `jimag-*`, so CreateRole was refused. Named `jimag-<env>-eks-node`.
- Karpenter's SQS queue and EventBridge rules had no grants at all. Added,
  scoped to `jimag-*`.

### `-replace` on the EKS cluster: "Cluster already exists"

To move the cluster onto the right key, `terraform apply -replace` on the
cluster failed with `ResourceInUseException: Cluster already exists`. Something
depending on the cluster inside the EKS module uses `create_before_destroy`,
and Terraform applies that rule to everything it depends on too. So it tried
to create the new cluster before deleting the old one, and cluster names are
unique. Nothing had been destroyed: state and the live cluster were unchanged.

**Fix:** two steps. `terraform destroy -target` on the cluster (13 resources,
only the cluster and what hangs off it), then a normal `terraform apply`.
Renaming the cluster would also have worked, but the name is read by
Karpenter, the identity layer, the GitOps node class and `aws eks get-token`.

**Lesson:** before assuming a failed apply broke something, compare state and
the real resource. Here the failure happened before any change.

### A parameter nobody published

```
reading SSM Parameter (/jimag-dev/observability/log-group-arn): couldn't find resource
```

The identity layer reads the workload log group ARN to scope the Fluent Bit
role. The network layer creates that log group but never published its ARN.
Every parameter a layer reads must be written by an earlier one, and nothing
checked that. A one-line loop over each layer's `aws_ssm_parameter` names
against the account found this was the only gap.

## Bringing up the cluster (December 2026)

Terraform finished; then the cluster had to actually work. The diagnosis
commands for every entry below are collected in
[runbooks/troubleshooting.md](runbooks/troubleshooting.md).

### ArgoCD's image pull: 403 from S3

ArgoCD's pre-install hook timed out after 15 minutes. `describe pod` showed
`ImagePullBackOff` with `403 Forbidden` from
`s3.us-east-1.amazonaws.com/quayio-production-s3`. quay.io serves image layers
from S3 in us-east-1, the same region as the VPC, so the pull went through the
S3 gateway endpoint, whose policy only allows this account's buckets (an
exfiltration control). The dev tfvars comment had predicted it: "if it blocks
a registry, dev finds out before prod does."

**Fix:** approved exceptions in `s3_endpoint_external_bucket_arns`:
`quayio-production-s3`, `prod-registry-k8s-io-<region>` (registry.k8s.io) and,
when Grafana hit the same thing, `docker-images-prod` (Docker Hub).

### Helm and Terraform kept separate records

After fixing the pull, `terraform apply` failed with `cannot re-use a name that
is still in use`. The failed CI run had created the Helm release (Helm stores it
as a Secret in the namespace) but Terraform never recorded it. Two tools, two
sources of truth. `helm uninstall`, then apply.

### The root Application was named "0"

```
unable to decode "": json: cannot unmarshal number into Go struct field ObjectMeta.metadata.name of type string
```

argocd-apps 2.x takes a map keyed by Application name; 1.x took a list. Given a
list, the chart's `range $name, $app` used the index as the name. Proved with
`helm template` both ways before changing the module.

### ArgoCD rejected the whole first sync

`NodePool`, `EC2NodeClass` and `ClusterIssuer` are defined by CRDs that the
Karpenter and cert-manager Applications install in an earlier wave of the
same sync. ArgoCD validates every resource up front, so three unknown kinds
invalidated everything, and none of the child Applications were created. Fixed
with `SkipDryRunOnMissingResource=true` (as the ClusterSecretStores already
had), a later wave for the issuer, and a retry policy on the root app, because
ArgoCD does not wait for a child app to be healthy before the next wave.

### "Too many pods" with CPU at 36%

A t3.medium holds 17 pods: each pod needs a VPC IP, and the instance type caps
ENIs and IPs per ENI. The platform stack filled two nodes, including the slot
Karpenter needed, so the component meant to add nodes couldn't run. Dev's
system group went to three nodes. VPC CNI prefix delegation (110 pods per
t3.medium) is the real fix; see known-gaps.

The managed node group ignores `desired_size` changes (the EKS module sets
`ignore_changes`), so raising the minimum in Terraform alone would be rejected
by AWS. Scaled once with `aws eks update-nodegroup-config`, then made the
tfvars match.

### Storage: no driver, then no default

Prometheus's volume claim stayed Pending. First, there was no EBS CSI driver,
and the in-tree `gp2` provisioner no longer exists. The driver was added as an
EKS add-on with a Pod Identity role. Then it crash-looped:

```
jimag-dev-eks-node is not authorized to perform: eks-auth:AssumeRoleForPodIdentity
```

The Pod Identity agent uses the node role to fetch pod credentials, and
`eks-auth` is a separate service from `eks`, so `eks:*` in the platform
boundary didn't cover it. Every Pod Identity association would have failed the
same way. Finally, `no storage class is set`: EKS no longer marks `gp2` as
default. GitOps now ships a default, encrypted `gp3` class, and Kubernetes
assigns it to claims that were already waiting.

### Grafana's secret that nothing created

`secret "grafana-admin" not found`. The values pointed at an existing secret
"populated by External Secrets", but no ExternalSecret existed. An External
Secrets `Password` generator now creates it inside the cluster, so the
credential is in no repository, no state file and no secret store.

### Karpenter, five problems deep

Each fix revealed the next one, because Karpenter only reports its next missing
dependency:

1. **Pending: node affinity.** The chart pins the controller to nodes labelled
   `karpenter.sh/controller=true`. The system node group now carries it.
2. **AssumeRoleWithWebIdentity denied.** The IAM role trusted
   `kube-system:karpenter`; ArgoCD names the Helm release after the
   Application, so the chart created `dev-karpenter`. Pinned
   `serviceAccount.name`.
3. **`karpenter version is not compatible with K8s version 1.33`.** GitOps
   pinned 1.1.1; 1.33 needs 1.5 or later. Upgraded to 1.8.7 and granted
   `ec2:DescribeCapacityReservations`, which 1.6+ calls by default.
4. **`ignoring nodepool, not ready`, `SecurityGroupsReady=False`.** Subnets
   carried `karpenter.sh/discovery`; the node security group didn't. Tagged via
   the EKS module's `node_security_group_tags`.
5. **`CreateInstanceProfile` denied by the boundary.** Karpenter 1.x creates
   profiles under `instance-profile/karpenter/<region>/<cluster>/...`; the
   platform boundary only allowed top-level `jimag-*` names.

**Lesson:** a controller that is Running is not a controller that is working.
Read its status conditions and its logs, not just its pod status.

### What destroy would have missed

Before the first teardown: Karpenter's instances, the ingress-nginx load
balancer and the Prometheus EBS volume were all created by Kubernetes, not
Terraform. The root Application has no finalizer, so deleting ArgoCD removes
none of them, and the network destroy would fail on their ENIs while they kept
billing. The teardown now removes them from inside the cluster first:
[runbooks/dev-teardown.md](runbooks/dev-teardown.md).

### The destroy workflow could never have run

Reading the workflow before the first teardown: it runs in the GitHub
Environment `destroy-dev`, which did not exist, and which the apply role's
trust policy did not list. It would have failed at the AWS login with a
generic `Not authorized to perform sts:AssumeRoleWithWebIdentity`. A path that
has never been exercised should be read before it's needed. The apply role
now trusts `environment:destroy-dev`, created with a required reviewer.

### The teardown stopped halfway, and EKS billed at six times the rate

The first destroy failed in the platform layer and nobody noticed: the
billing alert two days later did. Two of our own policies blocked the delete:

- `DeleteOpenIDConnectProvider` was explicitly denied by `jimag-ci-guardrails`.
  The guardrail was meant to protect the shared GitHub OIDC provider but
  denied every OIDC provider, including the one each EKS cluster gets. The
  apply role could also create EKS providers but never delete them.
- `RemoveRoleFromInstanceProfile`: Karpenter had created an instance profile
  for its node role, Terraform can't delete a role that is still in one, and
  the apply role had no grant for it.

Data and network were never reached, so RDS and the NAT gateway kept running.
The bigger cost was elsewhere. Of $42 for the month, $33 was EKS, almost all
of it `AmazonEKS-Hours:extendedSupport`: Kubernetes 1.33 left standard support
on 2026-07-28, so the cluster cost $0.60/hour instead of $0.10.

**Fixes:** the guardrail now names only the GitHub provider's ARN; the apply
role can delete what it creates (EKS OIDC providers) and clean up Karpenter's
instance profiles; the teardown deletes the EC2NodeClass so Karpenter removes
its own profile.

**Lessons:**
- The identity that creates a resource must be able to delete it. A guardrail
  protects a specific shared thing by ARN; written as `*`, it blocks the
  lifecycle it was meant to protect.
- The destroy path is code that runs rarely, so it breaks quietly. Check its
  result, and the bill, every time.
- Pin a Kubernetes version inside standard support and track its end date.
  `aws eks describe-cluster-versions` lists them.

### After the teardown, every pull request failed its plan

The PR plan job skipped layers that "have no state yet", checked by whether
the state file exists. A destroy empties the state but leaves the file, so
with dev down the job planned every layer, and each failed reading SSM
parameters the layer below no longer published. The check now counts
resources in the state instead. The general point: "never created" and
"destroyed" look the same to a human but not to a check that tests for a
file's existence.

### Merging a PR rebuilt the environment we had just torn down

Dev applies on every push to main, and its GitHub Environment had no required
reviewer. The first merge after a teardown started recreating dev; we
cancelled it partway through the data layer. The cancel killed Terraform
before it wrote state, so the RDS instance, bucket, security group and
CloudFront policies existed in AWS but in no state file, and the data state
stayed locked. They were removed by hand, the lock released with
`terraform force-unlock`, and network destroyed by the workflow.

**Fix:** a push applies dev only while the repository variable `DEV_ENABLED`
is `true`; unset counts as off. A manual run always applies.

**Lessons:** auto-apply needs an off switch for an environment that is
sometimes down. Cancelling a Terraform apply is not free: anything created
but not yet saved becomes an orphan only an inventory will find.
