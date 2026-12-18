# Tearing down dev

`terraform destroy` only removes what Terraform created. Kubernetes creates
AWS resources of its own, and Terraform doesn't know about them:

| Created by | AWS resource |
|---|---|
| Karpenter | EC2 instances, launch templates, an instance profile |
| ingress-nginx (`Service type: LoadBalancer`) | a Network Load Balancer and its security group |
| EBS CSI driver (PersistentVolumeClaims) | EBS volumes |

Left in place, they keep billing, and they hold network interfaces in the VPC,
so the network layer's destroy fails. Remove them from inside the cluster
first, while the controllers that own them are still running.

## 0. Switch off auto-apply

```bash
gh variable set DEV_ENABLED --body false
```

Without this, the next merge to main recreates dev. To bring dev back, run
Actions → terraform → dev by hand, then `gh variable set DEV_ENABLED --body true`.

## 1. Merge first

Every merge to `main` applies dev. Merge anything pending **before** the
teardown and let that run finish, or the next merge rebuilds the environment.

## 2. Remove what Kubernetes created

```bash
K="kubectl --context jimag-dev"

# Stop ArgoCD putting things back while you delete them
$K -n argocd scale statefulset argo-cd-argocd-application-controller --replicas=0

# Karpenter drains and terminates its own nodes
$K delete nodepool --all
$K get nodeclaims -w                         # wait until empty (~1-2 min)

# Then its node class, so Karpenter deletes the instance profile it created
$K delete ec2nodeclass --all

# The load balancer
$K get svc -A | grep LoadBalancer
$K -n ingress-nginx delete svc dev-ingress-nginx-controller

# Disks (the CSI driver deletes the EBS volumes)
$K delete pvc -A --all
```

## 3. Check AWS is clean

The checks below must come back empty before you destroy. Afterwards, check
the bill too: a failed destroy is quiet, and the cluster alone costs
$0.10/hour, or $0.60/hour once its Kubernetes version leaves standard support.

```bash
# No Karpenter instances
aws ec2 describe-instances --region us-east-1 \
  --filters Name=tag:karpenter.sh/nodepool,Values=default Name=instance-state-name,Values=pending,running,stopping \
  --query 'Reservations[].Instances[].InstanceId' --output text

# No load balancer left in the dev VPC
VPC=$(aws ssm get-parameter --name /jimag-dev/network/vpc-id --with-decryption --query Parameter.Value --output text)
aws elbv2 describe-load-balancers --region us-east-1 --query "LoadBalancers[?VpcId=='$VPC'].LoadBalancerName" --output text

# No unattached volumes from the cluster
aws ec2 describe-volumes --region us-east-1 --filters Name=tag:kubernetes.io/created-for/pvc/name,Values='*' \
  --query 'Volumes[].[VolumeId,State]' --output text
```

All three should print nothing.

## 4. Destroy

GitHub → Actions → **terraform destroy (dev)** → Run workflow, type `dev` to
confirm. Layers go in reverse: gitops, identity, platform, data, network.
Expect 20 to 30 minutes, most of it EKS and CloudFront.

If the run fails, read the error before re-running. Each failure so far has
been a permission the destroy path needed and the apply path never did.

## 5. After

```bash
aws eks list-clusters --region us-east-1                           # empty
aws rds describe-db-instances --region us-east-1 --query 'DBInstances[].DBInstanceIdentifier'
aws ec2 describe-nat-gateways --region us-east-1 --filter Name=state,Values=available --query 'NatGateways[].NatGatewayId'
```

- The KMS key enters a 7-day deletion window. The next apply creates a new one.
- Rebuilding is a normal dev apply (dispatch **terraform** → `dev`, or merge
  to `main`).
- Global (budgets, DNS) is untouched and stays applied.
