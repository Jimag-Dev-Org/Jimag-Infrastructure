environment = "prod"
aws_region  = "us-west-2"
name_prefix = "jimag-prod-dr"
owner       = "platform"

kubernetes_version = "1.33"

node_instance_types = ["m6i.large"]
node_capacity_type  = "ON_DEMAND"

# Pilot light. Everything is in code; nothing is running. Failover raises these
# and applies. An EKS control plane still costs ~$73/month, so this root is
# applied only during a game day or a real failover.
node_min_size     = 0
node_desired_size = 0
node_max_size     = 9

control_plane_log_retention_days = 90
