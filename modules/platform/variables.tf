variable "name_prefix" {
  description = "Prefix for resource names, e.g. jimag-prod."
  type        = string
  nullable    = false
}

variable "kubernetes_version" {
  description = "EKS control plane version. Pin it; an unpinned version means an unplanned upgrade."
  type        = string
  default     = "1.33"
}

variable "vpc_id" {
  description = "VPC from the network layer."
  type        = string
  nullable    = false
}

variable "private_subnet_ids" {
  description = "Private subnets for the control plane ENIs and nodes."
  type        = list(string)
  nullable    = false
}

variable "permissions_boundary_arn" {
  description = "Boundary for the cluster and node group roles. Required — the CI apply role cannot create a role without it."
  type        = string
  nullable    = false
}

variable "kms_key_arn" {
  description = "CMK for envelope encryption of Kubernetes secrets at rest."
  type        = string
  nullable    = false
}

variable "endpoint_public_access" {
  description = "Expose the Kubernetes API publicly. Narrow with endpoint_public_access_cidrs, or disable and reach it through a bastion or VPN."
  type        = bool
  default     = true
}

variable "endpoint_public_access_cidrs" {
  description = "CIDRs allowed to reach the public API endpoint. 0.0.0.0/0 means the whole internet can attempt authentication."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "node_instance_types" {
  description = "Instance types for the managed node group."
  type        = list(string)
  default     = ["t3.medium"]
}

variable "node_capacity_type" {
  description = "ON_DEMAND or SPOT."
  type        = string
  default     = "ON_DEMAND"

  validation {
    condition     = contains(["ON_DEMAND", "SPOT"], var.node_capacity_type)
    error_message = "node_capacity_type must be ON_DEMAND or SPOT."
  }
}

variable "node_min_size" {
  description = "Minimum nodes. 0 is valid and is what makes a pilot-light DR region cost nothing to keep in code."
  type        = number
  default     = 2
}

variable "node_max_size" {
  description = "Maximum nodes."
  type        = number
  default     = 6
}

variable "node_desired_size" {
  description = "Starting node count. Ignored after creation — the autoscaler owns it."
  type        = number
  default     = 3
}

variable "control_plane_log_types" {
  description = "Control plane logs shipped to CloudWatch."
  type        = list(string)
  default     = ["api", "audit", "authenticator", "controllerManager", "scheduler"]
}

variable "control_plane_log_retention_days" {
  description = "CloudWatch retention for control plane logs."
  type        = number
  default     = 30
}
