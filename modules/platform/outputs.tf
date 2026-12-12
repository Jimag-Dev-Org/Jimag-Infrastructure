output "cluster_name" {
  description = "EKS cluster name."
  value       = module.eks.cluster_name
}

output "cluster_endpoint" {
  description = "Kubernetes API endpoint."
  value       = module.eks.cluster_endpoint
}

output "cluster_certificate_authority_data" {
  description = "Base64 cluster CA, for configuring a Kubernetes client."
  value       = module.eks.cluster_certificate_authority_data
}

output "oidc_provider_arn" {
  description = "IAM OIDC provider ARN. The identity layer builds IRSA trust policies from it."
  value       = module.eks.oidc_provider_arn
}

output "oidc_issuer_url" {
  description = "Cluster OIDC issuer URL."
  value       = module.eks.cluster_oidc_issuer_url
}

output "node_security_group_id" {
  description = "Security group attached to nodes."
  value       = module.eks.node_security_group_id
}
