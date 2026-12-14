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

variable "enable_alb_controller" {
  description = "Create the ALB controller IRSA role. Production only; dev uses ingress-nginx."
  type        = bool
  default     = false
}

variable "human_cluster_admin_users" {
  description = "IAM user names given cluster-admin, in addition to the CI apply role. The account ID is resolved at run time."
  type        = list(string)
  default     = []
}