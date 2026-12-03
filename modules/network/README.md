# network

VPC, subnets, routing and egress for one environment in one region.

## Usage

```hcl
module "network" {
  source = "../../../../modules/network"

  name_prefix  = "jimag-prod"
  cluster_name = "jimag-prod-eks"
  vpc_cidr     = "10.10.0.0/16"
  az_count     = 3
}
```

## Addressing

All subnets are derived from `vpc_cidr`. With `10.0.0.0/16` and three AZs:

```
10.0.0.0/18     private  az-a     ┐
10.0.64.0/18    private  az-b     ├ 16 382 addresses each
10.0.128.0/18   private  az-c     ┘
10.0.192.0/24   public   az-a     ┐
10.0.193.0/24   public   az-b     ├ 251 addresses each
10.0.194.0/24   public   az-c     ┘
10.0.195.0+     free
```

Private subnets are large because the VPC CNI gives every pod a real VPC
address — pod density is bounded by subnet size, not node capacity. A `/24` per
AZ caps the cluster near 250 pods and surfaces as pods stuck `Pending`.

## Inputs

| Name | Type | Default | Required |
|---|---|---|---|
| `name_prefix` | string | — | yes |
| `cluster_name` | string | — | yes |
| `vpc_cidr` | string | `10.0.0.0/16` | no |
| `az_count` | number | `3` | no |
| `single_nat_gateway` | bool | `false` | no |
| `enable_flow_logs` | bool | `true` | no |
| `flow_log_retention_days` | number | `30` | no |

## Outputs

`vpc_id`, `vpc_cidr_block`, `private_subnet_ids`, `public_subnet_ids`,
`availability_zones`, `nat_gateway_public_ips`

## Notes

- `single_nat_gateway` saves ~$32/month per AZ and makes that AZ a single point
  of failure for all egress. Dev only.
- Each private subnet gets its own route table when NAT is per-AZ, so each
  points at the gateway in its own zone.
- Subnets carry `kubernetes.io/role/elb` and `internal-elb` tags. Without them
  the load balancer controller fails with a subnet discovery error that doesn't
  mention tags.
- The default security group is stripped of rules — it can't be deleted, so
  anything landing on it fails closed.
- There's an S3 gateway endpoint. Without it, image traffic crosses NAT and is
  billed per GB.
