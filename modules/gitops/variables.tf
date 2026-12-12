variable "name_prefix" {
  description = "Prefix used in the root Application name, e.g. jimag-prod."
  type        = string
  nullable    = false
}

variable "environment" {
  description = "Environment name. Selects the path in the GitOps repository."
  type        = string
  nullable    = false
}

variable "argocd_chart_version" {
  description = "argo-cd Helm chart version. Pin it — an unpinned chart upgrades itself on the next apply."
  type        = string
  default     = "7.7.11"
}

variable "argocd_apps_chart_version" {
  description = "argocd-apps Helm chart version, used for the root Application."
  type        = string
  default     = "2.0.2"
}

variable "gitops_repo_url" {
  description = "GitOps repository ArgoCD syncs from."
  type        = string
  default     = "https://github.com/Jimag-Dev-Org/Jimag-GitOps.git"
}

variable "gitops_target_revision" {
  description = "Branch or tag to track."
  type        = string
  default     = "main"
}

variable "gitops_path" {
  description = "Path within the repository holding this environment's root manifests."
  type        = string
  default     = null
}

variable "high_availability" {
  description = "Run ArgoCD in HA mode: redis-ha plus multiple replicas of each component. Production yes, dev no."
  type        = bool
  default     = false
}

variable "server_service_type" {
  description = "Service type for the ArgoCD API server. ClusterIP plus port-forward is the safe default; the UI does not need to be on the internet."
  type        = string
  default     = "ClusterIP"

  validation {
    condition     = contains(["ClusterIP", "LoadBalancer", "NodePort"], var.server_service_type)
    error_message = "server_service_type must be ClusterIP, LoadBalancer or NodePort."
  }
}
