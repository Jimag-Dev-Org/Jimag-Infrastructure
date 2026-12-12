# Disaster recovery strategy

- **Tier:** pilot light
- **Primary:** `prod/us-east-1`
- **Standby:** `prod/us-west-2`
- **Status:** written, not yet exercised — **no measured RTO or RPO exists**

> A DR plan that has never been executed is not a DR plan. The targets below are
> targets. The measured numbers go in `gameday-<date>.md` and, until a game day
> has run, this document is a hypothesis.

## Targets

| | Target | Measured |
|---|---|---|
| RTO — time to serve traffic from `us-west-2` | 60 minutes | not yet measured |
| RPO — acceptable data loss | 5 minutes | not yet measured |

RPO is bounded by RDS cross-region replica lag, normally seconds to low minutes.
RTO is dominated by two things: EKS control plane creation (~10–15 minutes) and
node group readiness, because the pilot light runs no compute.

## Why pilot light

| Tier | Standby cost | RTO | Verdict |
|---|---|---|---|
| Backup & restore | ~$0 | hours | RPO depends on snapshot age; too slow |
| **Pilot light** | ~$60/mo | ~1 hour | **Chosen** |
| Warm standby | ~$150/mo | ~10 min | Cost not justified at current traffic |
| Active/active | ~$300/mo | seconds | Needs multi-region writes; out of scope |

Pilot light means **data replicates continuously; compute is at zero**. The DR
region's VPC, KMS key, S3 bucket, ECR repositories and database replica exist and
are always current. The EKS cluster is written but not applied — an idle control
plane still costs ~$73/month.

Everything needed for failover is in code. Failover is an apply, not an
improvisation.

## What replicates, and by what mechanism

| Asset | Mechanism | Lag |
|---|---|---|
| Database | RDS cross-region read replica | seconds–minutes |
| Car images | S3 CRR with Replication Time Control | 99.99% within 15 min |
| Container images | ECR replication rule | minutes |
| Cluster configuration | Git (`Jimag-GitOps`) | n/a — pulled at failover |
| Secrets | RDS-managed, replicated with the database | n/a |

Cluster state is deliberately not replicated. It does not need to be: ArgoCD
reconstructs the entire cluster from Git. That is the main operational benefit of
GitOps here, and it is why the DR region needs no Kubernetes backup tooling.

## Dependency direction

The rule is that DR may depend on primary, and primary must never depend on DR —
otherwise a DR problem blocks a production apply.

**There is one exception, and it is unavoidable.** S3 replication configuration
lives on the *source* bucket, so the primary's `data` layer references the DR
bucket ARN and the DR region's KMS key.

This is a reference to an ARN, not an operational dependency. If the DR region is
entirely unavailable, the primary continues serving; objects queue for
replication and drain when DR returns. What it does mean is that a `terraform
apply` of the primary `data` layer requires the DR `network` layer to have been
applied at least once.

## Apply order

No tooling enforces this — it is documented, and CI applies layers in sequence.

```
1.  environments/global/us-east-1              hosted zone lookup
2.  environments/prod/us-west-2/network        DR VPC + KMS key
3.  environments/prod/us-east-1/network        primary VPC + KMS + ACM
4.  environments/prod/us-east-1/data           primary DB, bucket, replication
5.  environments/prod/us-west-2/data           DR replica, bucket, ECR
6.  environments/prod/us-east-1/platform       primary EKS
7.  environments/prod/us-east-1/identity       IRSA
8.  environments/prod/us-east-1/gitops         ArgoCD
```

Steps 2 and 3 can run in either order. Step 4 requires step 2 (it reads the DR
KMS key). Step 5 requires step 4 (it replicates from the primary database). There
is no cycle: the primary needs only DR's *network* output, DR needs only the
primary's *data* output.

The DR `platform`, `identity` and `gitops` layers are **not applied** in normal
operation.

## Failover procedure

Assumes `us-east-1` is unavailable. Run from a machine with the apply role.

**1. Confirm the primary is genuinely down.** An ALB health check failure is not
a regional outage. Check the AWS Health Dashboard and attempt the API endpoint
directly. Failing over unnecessarily is itself an outage.

**2. Promote the database replica.** This is the irreversible step — a promoted
replica cannot be demoted, and the original primary becomes divergent.

```bash
aws rds promote-read-replica \
  --db-instance-identifier jimag-prod-dr-inventory-db \
  --region us-west-2
```

Wait for status `available`. Typically 2–5 minutes.

**3. Stand up DR compute.** The standby VPC has no NAT and no interface
endpoints, so open egress first — without it nodes can't pull images or join the
cluster. In `network/terraform.tfvars` set `enable_nat_gateway = true` and copy
`interface_endpoints` from `prod/us-east-1`. Then raise the node group from zero:

```bash
cd environments/prod/us-west-2/network && terraform apply   # ~3 min for NAT

cd ../platform
# node_min_size = 3, node_desired_size = 3
# node_min_size = 3, node_desired_size = 3
terraform apply

cd ../identity  && terraform apply
cd ../gitops    && terraform apply
```

EKS control plane creation is the dominant cost here, ~10–15 minutes.

**4. Let ArgoCD rebuild the cluster.** It syncs `Jimag-GitOps` and recreates every
add-on and workload. No manual manifest application.

**5. Shift DNS.** Update the Route53 record to the DR load balancer. TTL is 60
seconds, so propagation is fast.

**6. Verify.** `/` serves the frontend, `/api/cars` returns data, and the data
returned is current to within the RPO.

## Failback procedure

Failback is riskier than failover, because the DR region now holds the only
current copy of the data. Do not rush it.

1. Confirm `us-east-1` is healthy and stable — hours, not minutes.
2. Rebuild the primary database as a replica **of DR**, reversing the direction.
3. Let it catch up; confirm lag is near zero.
4. Schedule a brief maintenance window. This one is not zero-downtime.
5. Stop writes, promote the primary, shift DNS back.
6. Re-establish DR replication in the original direction.
7. Scale DR compute back to zero.

## Game days

Required at least twice a year, and after any change to this document.

Each produces `docs/dr/gameday-<YYYY-MM-DD>.md` recording: what was destroyed or
simulated, a timestamped timeline, **measured** RTO and RPO against target, what
went wrong, and what changed as a result.

The first game day has not yet been run. Until it has, the numbers at the top of
this document are aspirations, and should be described that way to anyone who
asks.

## Known gaps

- **Never executed.** The largest gap by far.
- **DNS failover is manual.** A Route53 health check with automatic failover
  routing would remove a human step from the critical path, at the cost of
  automatic failover being able to trigger on a false positive.
- **ECR replication is not yet configured.** Written up here; the rule itself is
  still to be added to the `data` module.
- **No cross-region KMS key for Secrets Manager.** The RDS-managed credential
  replicates with the database, but any future application secret would need a
  multi-region key.
- **Failback is untested** and, unlike failover, involves planned downtime.
