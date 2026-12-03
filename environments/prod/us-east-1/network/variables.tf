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

variable "vpc_cidr" {
  description = "CIDR for the VPC. Must not overlap any other environment."
  type        = string
}

variable "az_count" {
  description = "Availability zones to span."
  type        = number
  default     = 3
}

variable "single_nat_gateway" {
  description = "Share one NAT gateway. Saves cost; makes one AZ a single point of failure for all egress."
  type        = bool
  default     = false
}

variable "enable_flow_logs" {
  description = "VPC flow logs."
  type        = bool
  default     = true
}

variable "flow_log_retention_days" {
  description = "Flow log retention."
  type        = number
  default     = 30
}

variable "kms_deletion_window_in_days" {
  description = "Waiting period before a scheduled key deletion completes."
  type        = number
  default     = 30
}

variable "enable_acm_certificate" {
  description = "Issue an ACM certificate. Production only — dev uses cert-manager."
  type        = bool
  default     = false
}

variable "certificate_domain_name" {
  description = "Primary domain for the certificate."
  type        = string
  default     = null
}

variable "certificate_alternative_names" {
  description = "Additional names on the certificate."
  type        = list(string)
  default     = []
}

variable "workload_log_retention_days" {
  description = "Retention for container logs in CloudWatch."
  type        = number
  default     = 30
}

variable "alarm_email" {
  description = "Address subscribed to the alarm topic. A role alias, never a personal address."
  type        = string
  default     = null
}
