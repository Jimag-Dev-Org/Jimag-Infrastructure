# Architecture

How the Jimag Autos platform is put together on AWS.

## The boundary

> **Terraform owns AWS. ArgoCD owns the cluster.**

Terraform provisions VPC, EKS, RDS, S3, ECR, IAM, KMS and DNS — and installs
exactly one thing inside the cluster: ArgoCD. Everything else that runs on the
cluster is an ArgoCD Application in [Jimag-GitOps](https://github.com/Jimag-Dev-Org/Jimag-GitOps).

That single exception exists because something has to install ArgoCD, and ArgoCD
cannot install itself.

## Environments

| | Region | Purpose |
|---|---|---|
| `dev` | us-east-1 | Development. Cheap, destroyable, rehearses prod. |
| `prod` | us-east-1 | Primary production. |
| `prod` | us-west-2 | DR standby, pilot light. |

Region sits *below* environment. `prod/us-west-2` is production in a second
region, not a second production environment.

All three call identical modules and differ only in `terraform.tfvars`;
`make drift` enforces it.

## Layers

Each environment splits into five roots, one state file each, applied in order.
Splitting is by rate of change and blast radius — a node group change should not
share a state lock with the database.

```
network   ──▶  data   ──▶  platform  ──▶  identity  ──▶  gitops
  KMS            RDS          EKS           IRSA          ArgoCD
  VPC            S3           nodes         access        root app
  ACM            ECR          addons        entries
```

Layers pass values through **SSM Parameter Store**, never `terraform_remote_state`
— remote state couples a root to another root's internal structure, where a
parameter path is a contract.

## Regional layout

```
                        Internet
                           │
                 ┌─────────┴─────────┐
                 │   ALB (prod)      │   ← ACM certificate, per region
                 │   NLB+nginx (dev) │   ← cert-manager, Let's Encrypt staging
                 └─────────┬─────────┘
    ┌──────────────────────┼──────────────────────┐
    │ VPC 10.x.0.0/16      │                      │
    │                      │                      │
    │  public /24   ┌──────┴──────┐  public /24   │  ← NAT, load balancers
    │   az-a        │             │   az-b        │
    │               │             │               │
    │  private /18  │  EKS nodes  │  private /18  │  ← nodes, pods, RDS
    │   az-a        │  RDS        │   az-b        │
    └───────────────┴──────┬──────┴───────────────┘
                           │
              ┌────────────┴────────────┐
              │  S3 images   ECR   SSM  │  ← S3 via gateway endpoint
              └─────────────────────────┘
```

Private subnets are `/18` because the VPC CNI assigns a VPC address per pod — pod
density is bounded by subnet size, not node count.

## How a deploy reaches the cluster

```
app repo CI                GitOps repo                 cluster
────────────────────────────────────────────────────────────────────
build + push image  ──▶  PR bumps newTag in   ──▶  ArgoCD syncs
to ECR                   the overlay                the change
(jimag-gha-ecr-push)     kustomization.yaml
```

The `images:` transformer in each overlay is the single owner of the image tag.
ECR tags are immutable, so a deployed tag cannot be replaced without a commit.

## Ingress differs by environment, deliberately

| | dev | prod |
|---|---|---|
| Controller | ingress-nginx | AWS Load Balancer Controller |
| Load balancer | NLB | ALB |
| Certificates | cert-manager, Let's Encrypt **staging** | ACM, per region |

Dev stays fully testable in a local kind cluster with no AWS dependency, which is
what makes the whole verification strategy work. The cost is two ingress code
paths, and the prod path is first exercised in prod. Recorded in
[known-gaps.md](known-gaps.md).

## Observability

Split across both repos, deliberately.

| | Owner |
|---|---|
| CloudWatch log groups, retention, KMS, metric filters | Terraform — `modules/observability` |
| Alarm topic | Terraform |
| IRSA for Fluent Bit, External Secrets | Terraform — `modules/identity` |
| Prometheus, Grafana, Alertmanager, Fluent Bit pods | ArgoCD |
| ServiceMonitors, SLO rules, dashboards | ArgoCD |

Application logs go to stdout as JSON, Fluent Bit ships them to CloudWatch. The
log group is created by Terraform rather than by Fluent Bit, so retention and
encryption exist from the first line — a group the shipper creates has neither.

SLOs are defined in `inventory-svc/doc/slo-inventory-svc.md` and implemented as
Prometheus recording rules with multi-window burn-rate alerts. Every alert has a
runbook.

## Disaster recovery

Pilot light. Data replicates continuously; compute is at zero.

| Asset | Mechanism |
|---|---|
| Database | RDS cross-region read replica |
| Images | S3 CRR with Replication Time Control |
| Cluster state | Git — ArgoCD rebuilds it, nothing to replicate |

Full procedure and the (not yet measured) RTO/RPO targets in
[dr/strategy.md](dr/strategy.md).

## Security posture

- **Three CI identities.** Plan is read-only and reachable from pull requests;
  apply is Environment-gated; image push is scoped to ECR. [ADR 0001](adr/0001-split-ci-iam-roles.md)
- **Terraform never learns a secret.** RDS generates and rotates the database
  password; External Secrets reads it directly. `secretsmanager:GetSecretValue`
  is denied to every CI role. [ADR 0002](adr/0002-secrets-never-enter-state.md)
- **Every IAM role CI creates carries a permissions boundary**, enforced as a
  condition on `iam:CreateRole`.
- **One CMK per environment** encrypting SSM, RDS, S3, ECR and Kubernetes secrets.
- **Nodes and databases live only in private subnets.** The database has no
  egress rule at all.

## What this is not

- Not multi-account. Everything is in one AWS account, which is the largest
  deviation from what a company this shape would run. The layout would extend to
  multi-account by changing provider and backend configuration per environment.
- Not active/active. DR is a manual failover with a measured-in-minutes RTO.
- Not autoscaled at the node level. Node groups have min/max but no Karpenter or
  Cluster Autoscaler yet.
