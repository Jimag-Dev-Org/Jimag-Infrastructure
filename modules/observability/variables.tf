variable "name_prefix" {
  description = "Prefix for resource names, e.g. jimag-prod."
  type        = string
  nullable    = false
}

variable "kms_key_arn" {
  description = "CMK encrypting log groups. Application logs contain request paths and identifiers."
  type        = string
  nullable    = false
}

variable "workload_log_retention_days" {
  description = "Retention for container logs shipped by Fluent Bit."
  type        = number
  default     = 30

  validation {
    condition = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653],
    var.workload_log_retention_days)
    error_message = "CloudWatch accepts only specific retention values; 0 (never expire) is deliberately not one of them here."
  }
}

variable "alarm_email" {
  description = "Address subscribed to the alarm topic. Use a role alias, never a personal address."
  type        = string
  default     = null
}
