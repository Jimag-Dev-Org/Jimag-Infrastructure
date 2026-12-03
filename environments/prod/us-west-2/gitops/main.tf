# ArgoCD, and the root Application that hands the cluster over to GitOps.
#
# The helm provider is configured from SSM values the platform layer published,
# so they are known at plan time. Configuring it from resources created in the
# same apply is what made the previous single-root design need a toggle and a
# second apply.

data "aws_ssm_parameter" "cluster_name" {
  name = "/${var.name_prefix}/eks/cluster-name"
}

data "aws_ssm_parameter" "cluster_endpoint" {
  name = "/${var.name_prefix}/eks/cluster-endpoint"
}

data "aws_ssm_parameter" "cluster_ca" {
  name = "/${var.name_prefix}/eks/cluster-ca"
}

module "gitops" {
  source = "../../../../modules/gitops"

  name_prefix            = var.name_prefix
  environment            = var.environment
  argocd_chart_version   = var.argocd_chart_version
  gitops_repo_url        = var.gitops_repo_url
  gitops_target_revision = var.gitops_target_revision
  high_availability      = var.argocd_high_availability
  server_service_type    = var.argocd_server_service_type
}
