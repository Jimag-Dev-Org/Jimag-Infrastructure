environment = "dev"
aws_region  = "us-east-1"
name_prefix = "jimag-dev"
owner       = "platform"

argocd_high_availability   = false
argocd_server_service_type = "ClusterIP"
gitops_target_revision     = "main"
