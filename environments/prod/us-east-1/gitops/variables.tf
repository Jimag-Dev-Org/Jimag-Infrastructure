variable "environment" {
  description = "Environment name, e.g. dev or prod."
  type        = string
  nullable    = false
}

variable "aws_region" {
  description = "Region this root operates in."
  type        = string
  nullable    = false
}

variable "name_prefix" {
  description = "Prefix shared by every resource in this environment and region."
  type        = string
  nullable    = false
}

variable "owner" {
  description = "Team accountable for these resources."
  type        = string
  default     = "platform"
}

variable "argocd_chart_version" {
  description = "argo-cd Helm chart version."
  type        = string
  default     = "7.7.11"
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

variable "argocd_high_availability" {
  description = "Run ArgoCD in HA mode."
  type        = bool
  default     = false
}

variable "argocd_server_service_type" {
  description = "Service type for the ArgoCD API server."
  type        = string
  default     = "ClusterIP"
}
