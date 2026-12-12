output "argocd_namespace" {
  description = "Namespace ArgoCD runs in."
  value       = module.gitops.argocd_namespace
}

output "root_application_name" {
  description = "Name of the app-of-apps Application."
  value       = module.gitops.root_application_name
}

output "gitops_path" {
  description = "Path in the GitOps repository this environment syncs from."
  value       = module.gitops.gitops_path
}
