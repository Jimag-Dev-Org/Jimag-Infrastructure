# karpenter

The AWS side of Karpenter: the controller's identity, the identity it gives
nodes, and the queue that warns it a node is about to disappear.

`NodePool` and `EC2NodeClass` — what actually gets provisioned — are Kubernetes
resources and live in Jimag-GitOps.

## Usage

```hcl
module "karpenter" {
  source = "../../../../modules/karpenter"

  name_prefix              = var.name_prefix
  cluster_name             = module.platform.cluster_name
  oidc_provider_arn        = module.platform.oidc_provider_arn
  oidc_issuer_url          = module.platform.oidc_issuer_url
  permissions_boundary_arn = local.workload_boundary_arn
}
```

## Inputs

`name_prefix`, `cluster_name`, `oidc_provider_arn`, `oidc_issuer_url`,
`permissions_boundary_arn` — all required. `namespace` (`kube-system`) and
`service_account` (`karpenter`) have defaults.

## Outputs

`controller_role_arn`, `node_role_name`, `interruption_queue_name`

## Notes

- Karpenter doesn't replace the managed node group entirely. Something has to run
  Karpenter itself and CoreDNS, so the platform module keeps a small system node
  group and Karpenter handles the rest.
- `iam:PassRole` is scoped to the node role and conditioned on
  `iam:PassedToService = ec2.amazonaws.com`. PassRole on a wildcard is how a
  controller becomes an administrator.
- Termination is conditioned on `ec2:ResourceTag/kubernetes.io/cluster/<name> =
  owned`, so the controller can only terminate instances it created for this
  cluster.
- Nodes need an `aws_eks_access_entry` of type `EC2_LINUX`. Without it they
  launch, boot and never join — which looks like an EC2 problem rather than an
  auth one.
- The interruption queue matters for spot: reclaims give two minutes' notice, and
  without the queue Karpenter finds out when the node stops responding.
- Subnets and security groups must carry `karpenter.sh/discovery = <cluster>`.
  The network module applies it.
