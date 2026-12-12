environment = "dev"
aws_region  = "us-east-1"
name_prefix = "jimag-dev"
owner       = "platform"

kubernetes_version = "1.33"

node_instance_types = ["t3.medium"]
node_capacity_type  = "ON_DEMAND"
node_min_size       = 2
node_desired_size   = 2
node_max_size       = 4

control_plane_log_retention_days = 14
