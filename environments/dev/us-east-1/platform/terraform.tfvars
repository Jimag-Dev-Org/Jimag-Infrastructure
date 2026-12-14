environment = "dev"
aws_region  = "us-east-1"
name_prefix = "jimag-dev"
owner       = "platform"

kubernetes_version = "1.33"

node_instance_types = ["t3.medium"]
node_capacity_type  = "ON_DEMAND"
# A t3.medium holds 17 pods (an ENI/IP limit, not CPU or memory). The platform
# stack alone fills two, which left Karpenter itself unschedulable, so it could
# never add capacity. Three gives headroom; prefix delegation is the real fix.
node_min_size     = 3
node_desired_size = 3
node_max_size     = 4

control_plane_log_retention_days = 14
