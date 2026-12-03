output "argocd_namespace" {
  description = "Namespace ArgoCD runs in."
  value       = helm_release.argocd.namespace
}

output "argocd_chart_version" {
  description = "Deployed argo-cd chart version."
  value       = helm_release.argocd.version
}

output "root_application_name" {
  description = "Name of the app-of-apps Application."
  value       = "${var.name_prefix}-root"
}

output "gitops_path" {
  description = "Path in the GitOps repository this environment syncs from."
  value       = local.gitops_path
}
