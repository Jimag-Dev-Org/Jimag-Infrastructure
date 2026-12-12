variable "name_prefix" {
  description = "Prefix for resource names, e.g. jimag-prod."
  type        = string
  nullable    = false
}

variable "cluster_name" {
  description = "EKS cluster Karpenter provisions nodes for."
  type        = string
  nullable    = false
}

variable "oidc_provider_arn" {
  description = "Cluster OIDC provider ARN, for the controller's IRSA trust policy."
  type        = string
  nullable    = false
}

variable "oidc_issuer_url" {
  description = "Cluster OIDC issuer URL."
  type        = string
  nullable    = false
}

variable "permissions_boundary_arn" {
  description = "Boundary for the controller and node roles."
  type        = string
  nullable    = false
}

variable "namespace" {
  description = "Namespace Karpenter runs in."
  type        = string
  default     = "kube-system"
}

variable "service_account" {
  description = "Karpenter's ServiceAccount name."
  type        = string
  default     = "karpenter"
}
