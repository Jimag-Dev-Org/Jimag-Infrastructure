# platform

EKS cluster, managed node group and addons. Wraps
`terraform-aws-modules/eks`, pinned to `~> 21.0`.

Installs nothing into the cluster — that's the `gitops` layer's job.

## Usage

```hcl
module "platform" {
  source = "../../../../modules/platform"

  name_prefix              = "jimag-prod"
  vpc_id                   = local.vpc_id
  private_subnet_ids       = local.private_subnet_ids
  permissions_boundary_arn = local.workload_boundary_arn
  kms_key_arn              = local.kms_key_arn

  node_instance_types = ["m6i.large"]
  node_min_size       = 3
  node_max_size       = 9
}
```

## Inputs

Required: `name_prefix`, `vpc_id`, `private_subnet_ids`,
`permissions_boundary_arn`, `kms_key_arn`.

| Name | Default |
|---|---|
| `kubernetes_version` | `1.33` |
| `endpoint_public_access` | `true` |
| `endpoint_public_access_cidrs` | `["0.0.0.0/0"]` |
| `node_instance_types` | `["t3.medium"]` |
| `node_capacity_type` | `ON_DEMAND` |
| `node_min_size` / `desired` / `max` | `2` / `3` / `6` |
| `control_plane_log_types` | api, audit, authenticator, controllerManager, scheduler |
| `control_plane_log_retention_days` | `30` |

## Outputs

`cluster_name`, `cluster_endpoint`, `cluster_certificate_authority_data`,
`oidc_provider_arn`, `oidc_issuer_url`, `node_security_group_id`

Also published to SSM under `/<name_prefix>/eks/`, which is how the `identity`
and `gitops` layers consume them without remote state.

## Notes

- This is the only community module in the repo. Node bootstrap, launch
  templates, addon ordering and control-plane/node security group rules are
  subtle enough to be worth deferring — see
  [ADR 0003](../../docs/adr/0003-module-strategy.md).
- `vpc-cni` and `eks-pod-identity-agent` are marked `before_compute`. Nodes that
  join before the CNI exists come up without pod networking.
- Kubernetes Secrets get envelope encryption via the CMK. Without it they're
  base64 in etcd and nothing more.
- `node_min_size = 0` is valid and intentional: it's what lets a pilot-light DR
  region stay in code without paying for nodes.
- `endpoint_public_access_cidrs` defaults to the whole internet. The API still
  requires authentication, but narrowing it is cheap and worth doing.
