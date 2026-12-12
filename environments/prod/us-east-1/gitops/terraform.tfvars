environment = "prod"
aws_region  = "us-east-1"
name_prefix = "jimag-prod"
owner       = "platform"

argocd_high_availability   = true
argocd_server_service_type = "ClusterIP"
gitops_target_revision     = "main"
