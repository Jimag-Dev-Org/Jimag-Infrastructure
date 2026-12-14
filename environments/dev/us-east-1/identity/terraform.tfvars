environment = "dev"
aws_region  = "us-east-1"
name_prefix = "jimag-dev"
owner       = "platform"

# Dev uses ingress-nginx, so there is no ALB and the controller role would grant
# privilege nothing uses.
enable_alb_controller     = false
human_cluster_admin_users = ["ihopethingsturnout"]