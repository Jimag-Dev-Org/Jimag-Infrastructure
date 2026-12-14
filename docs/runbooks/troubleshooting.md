# Troubleshooting runbook

How to find out why something isn't working, from a failed `terraform apply`
down to a pod that won't start. Every command here was used to diagnose a real
failure during the first build of dev; the matching write-ups are in
[engineering-notes.md](../engineering-notes.md#first-apply-to-aws-december-2026).

Work top to bottom. Each layer only matters once the one above it is healthy.

## 0. Access

```bash
aws sts get-caller-identity                     # who am I in AWS?
aws eks update-kubeconfig --name jimag-dev-eks --region us-east-1 --alias jimag-dev
kubectl --context jimag-dev get nodes           # can I reach the cluster?
```

`You must be logged in to the server` means your IAM identity has no EKS access
entry. People are granted cluster-admin through `human_cluster_admin_users` in
`environments/<env>/<region>/identity/terraform.tfvars`, never by hand.

```bash
# Who can get into the cluster (needs AWS CLI 2.15+; boto3 works on older CLIs)
aws eks list-access-entries --cluster-name jimag-dev-eks --region us-east-1
```

## 1. Terraform failed

Read the error for three things: the **action** (`iam:CreateRole`), the
**resource** (`role/default-eks-node-group-...`) and **which policy said no**.

| Message contains | Meaning | Where to look |
|---|---|---|
| `no identity-based policy allows` | The CI role lacks the permission | `bootstrap/github-oidc-iam/iam-apply*.tf` |
| `explicit deny in ... jimag-ci-guardrails` | A guardrail blocked it | `bootstrap/github-oidc-iam/iam-guardrails.tf` |
| `no permissions boundary allows` | The role's boundary caps it | `bootstrap/.../boundary.tf` (workloads) or `boundary-platform.tf` (EKS, nodes, Karpenter) |
| `KMS key ... not allowed` | The key policy, not IAM | `modules/kms/main.tf` |
| `Sensitive values ... for_each` | An SSM value is used as a key | wrap it in `nonsensitive()` in the root |
| `count ... cannot be determined until apply` | count depends on something not yet created | use a boolean known at plan time |
| `couldn't find resource` (SSM) | An earlier layer didn't publish it | that layer's `published` map |
| `already exists` | AWS has it; Terraform state doesn't, or wants a second copy | compare state with reality (below) |

```bash
# What does state think exists, vs. what's really there?
terraform state list | grep <name>
terraform state show '<address>'
aws <service> describe-... / list-...           # the real resource

# Plan locally against the real account before pushing (read-only)
terraform plan -lock=false
```

Bootstrap changes (CI roles, boundaries, guardrails) are applied locally by an
administrator. CI cannot change its own permissions.

## 2. A Helm release failed

```bash
helm --kube-context jimag-dev list -A --all            # status: deployed / failed / pending-*
helm --kube-context jimag-dev history <release> -n <ns>
```

| Symptom | Cause | Fix |
|---|---|---|
| `failed pre-install: timed out waiting for the condition` | a hook Job's pod never finished | find the pod (section 4) |
| `cannot re-use a name that is still in use` | Helm has a record Terraform doesn't | `helm uninstall <release> -n <ns>`, then apply |
| `cannot unmarshal number into ... metadata.name` | values in the wrong shape for the chart version | `helm template` locally and read the output |

```bash
# Render a chart locally to see exactly what it would create
helm pull <chart> --repo <url> --version <v> --untar
helm template test ./<chart> -f values.yaml
```

## 3. ArgoCD isn't syncing

```bash
kubectl --context jimag-dev -n argocd get applications

# Why did the last sync fail?
kubectl --context jimag-dev -n argocd get application <app> -o jsonpath=\
'{.status.operationState.message}{"\n"}{range .status.operationState.syncResult.resources[*]}{.kind}/{.name}: {.status} {.message}{"\n"}{end}'

# Which resources aren't healthy?
kubectl --context jimag-dev -n argocd get application <app> -o jsonpath=\
'{range .status.resources[?(@.health.status!="Healthy")]}{.kind}/{.namespace}/{.name} {.health.status} {.health.message}{"\n"}{end}'
```

The UI shows the same thing: `kubectl -n argocd port-forward svc/argo-cd-argocd-server 8080:80`,
then http://localhost:8080, user `admin`, password from
`kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d`.

| Message | Meaning | Fix |
|---|---|---|
| `one or more synchronization tasks are not valid` + `could not find <Kind>` | a resource's CRD is installed later in the same sync | `argocd.argoproj.io/sync-options: SkipDryRunOnMissingResource=true` and a later sync wave |
| `exceeded its progress deadline` | the Deployment's pods never became ready | not an ArgoCD problem, go to section 4 |
| `failed calling webhook ... no endpoints available` | the webhook's pods aren't running | fix those pods first |
| `retried 5 times` and stuck | retries exhausted | fix the cause, then **Sync** in the UI |

An `OutOfSync`/`Missing` resource is usually a symptom. Find the first thing
that actually failed.

## 4. A pod won't start

```bash
# Everything not running, cluster-wide
kubectl --context jimag-dev get pods -A | grep -vE "Running|Completed"

# The Events section at the bottom is almost always the answer
kubectl --context jimag-dev -n <ns> describe pod <pod>

# For crashes, the application's own error
kubectl --context jimag-dev -n <ns> logs <pod> --tail=50
kubectl --context jimag-dev -n <ns> logs <pod> --previous      # the run that crashed
kubectl --context jimag-dev -n <ns> logs <pod> | grep -E '"level":"(ERROR|FATAL)"|panic'
```

| Status / event | Meaning | Next |
|---|---|---|
| `Pending` + `Too many pods` | every node is at its pod limit (t3.medium: 17) | is Karpenter adding nodes? (section 5) |
| `Pending` + `didn't match Pod's node affinity/selector` | no node has the label the pod requires | `kubectl get pod -o jsonpath='{.spec.nodeSelector}'` vs `kubectl get nodes --show-labels` |
| `Pending` + `unbound immediate PersistentVolumeClaims` | its disk hasn't been created | section 6 |
| `ImagePullBackOff` + `403 Forbidden` from `s3...amazonaws.com` | the S3 gateway endpoint policy blocked the registry's layer bucket | add the bucket to `s3_endpoint_external_bucket_arns` |
| `ImagePullBackOff` + `not found` | the image or tag doesn't exist | check ECR / the tag in GitOps |
| `CreateContainerConfigError` + `secret ... not found` | a referenced Secret doesn't exist | who should create it? (ExternalSecret, chart) |
| `CrashLoopBackOff` | it starts, then exits | `logs --previous` |
| `CrashLoopBackOff` + `AssumeRoleWithWebIdentity` denied | IRSA trust doesn't match the service account | compare the role's trust `sub` with the pod's `serviceAccountName` |
| `CrashLoopBackOff` + `AssumeRoleForPodIdentity` denied | the node role (or its boundary) lacks `eks-auth:AssumeRoleForPodIdentity` | `boundary-platform.tf` |

```bash
# Which node has room?
kubectl --context jimag-dev describe nodes | grep -A6 "Allocated resources"
kubectl --context jimag-dev get nodes -o custom-columns=NAME:.metadata.name,PODS:.status.allocatable.pods
kubectl --context jimag-dev get pods -A -o wide --field-selector=status.phase=Running --no-headers | awk '{print $8}' | sort | uniq -c

# IRSA: what the role trusts vs. what the pod runs as
aws iam get-role --role-name <role> --query 'Role.AssumeRolePolicyDocument.Statement[0].Condition'
kubectl --context jimag-dev -n <ns> get pod <pod> -o jsonpath='{.spec.serviceAccountName}'
```

## 5. Karpenter isn't adding nodes

```bash
kubectl --context jimag-dev -n kube-system get pods -l app.kubernetes.io/name=karpenter
kubectl --context jimag-dev get nodepool,ec2nodeclass,nodeclaims

# The node class lists each dependency and whether it resolved
kubectl --context jimag-dev get ec2nodeclass default -o jsonpath=\
'{range .status.conditions[*]}{.type}={.status} {.reason}: {.message}{"\n"}{end}'

# What Karpenter is doing, and what it's refusing
kubectl --context jimag-dev -n kube-system logs -l app.kubernetes.io/name=karpenter -f \
  | grep -E "created nodeclaim|launched nodeclaim|ERROR"
```

Two replicas is normal: one leader, one standby. Read logs from the leader:
`kubectl -n kube-system get lease karpenter-leader-election -o jsonpath='{.spec.holderIdentity}'`.

| Condition / log | Cause |
|---|---|
| `ignoring nodepool, not ready` | the node class isn't Ready; read its conditions |
| `SecurityGroupsReady=False` | no security group tagged `karpenter.sh/discovery: <cluster>` |
| `SubnetsReady=False` | no subnets with that tag |
| `InstanceProfileReady` + `CreateInstanceProfile AccessDenied` | the controller policy or the platform boundary doesn't cover `instance-profile/karpenter/*` |
| `not compatible with K8s version` | the chart is older than the cluster's Kubernetes |

## 6. Storage

```bash
kubectl --context jimag-dev get storageclass                 # one should be (default)
kubectl --context jimag-dev get pvc -A
kubectl --context jimag-dev -n <ns> describe pvc <pvc>       # Events
kubectl --context jimag-dev -n kube-system get pods -l app.kubernetes.io/name=aws-ebs-csi-driver
```

`no storage class is set` means there is no default StorageClass. EKS doesn't
make `gp2` the default. A PVC that stays Pending with a class set usually
means the EBS CSI controller can't get credentials (section 4).

## 7. Looking from the AWS side

When you can't get into the cluster, AWS still knows a lot:

```bash
aws eks describe-cluster --name jimag-dev-eks --query 'cluster.[status,version]'
aws eks describe-nodegroup --cluster-name jimag-dev-eks --nodegroup-name <ng> --query 'nodegroup.[status,health.issues]'
aws eks describe-addon --cluster-name jimag-dev-eks --addon-name <addon> --query 'addon.[status,health.issues]'
aws ec2 describe-instances --filters Name=tag:eks:cluster-name,Values=jimag-dev-eks Name=instance-state-name,Values=running \
  --query 'Reservations[].Instances[].[InstanceId,InstanceType,LaunchTime]' --output table
```
