environment = "prod"
aws_region  = "us-west-2"
name_prefix = "jimag-prod-dr"
owner       = "platform"

argocd_high_availability   = true
argocd_server_service_type = "ClusterIP"
gitops_target_revision     = "main"
