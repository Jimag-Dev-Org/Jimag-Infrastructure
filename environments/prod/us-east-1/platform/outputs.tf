output "cluster_name" {
  description = "EKS cluster name."
  value       = module.platform.cluster_name
}

output "cluster_endpoint" {
  description = "Kubernetes API endpoint."
  value       = module.platform.cluster_endpoint
}

output "oidc_provider_arn" {
  description = "IAM OIDC provider ARN."
  value       = module.platform.oidc_provider_arn
}

output "karpenter_controller_role_arn" {
  description = "IRSA role for the Karpenter controller."
  value       = module.karpenter.controller_role_arn
}

output "karpenter_node_role_name" {
  description = "Role Karpenter assigns to nodes. Referenced by EC2NodeClass.spec.role."
  value       = module.karpenter.node_role_name
}
