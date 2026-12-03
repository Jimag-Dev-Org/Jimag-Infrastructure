environment = "prod"
aws_region  = "us-east-1"
name_prefix = "jimag-prod"
owner       = "platform"

kubernetes_version = "1.33"

node_instance_types = ["m6i.large"]
node_capacity_type  = "ON_DEMAND"
node_min_size       = 3
node_desired_size   = 3
node_max_size       = 9

control_plane_log_retention_days = 90
