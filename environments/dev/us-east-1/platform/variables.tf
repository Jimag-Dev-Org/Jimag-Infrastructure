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

variable "kubernetes_version" {
  description = "EKS control plane version."
  type        = string
  default     = "1.33"
}

variable "endpoint_public_access" {
  description = "Expose the Kubernetes API publicly."
  type        = bool
  default     = true
}

variable "endpoint_public_access_cidrs" {
  description = "CIDRs allowed to reach the public API endpoint."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "node_instance_types" {
  description = "Node instance types."
  type        = list(string)
  default     = ["t3.medium"]
}

variable "node_capacity_type" {
  description = "ON_DEMAND or SPOT."
  type        = string
  default     = "ON_DEMAND"
}

variable "node_min_size" {
  description = "Minimum nodes. 0 keeps a pilot-light region in code at no compute cost."
  type        = number
  default     = 2
}

variable "node_max_size" {
  description = "Maximum nodes."
  type        = number
  default     = 6
}

variable "node_desired_size" {
  description = "Starting node count."
  type        = number
  default     = 3
}

variable "control_plane_log_retention_days" {
  description = "Control plane log retention."
  type        = number
  default     = 30
}
