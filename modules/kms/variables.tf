variable "name" {
  description = "Key name, used for the alias. Becomes alias/<name>."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.name))
    error_message = "name must be lowercase kebab-case, e.g. jimag-prod-platform."
  }
}

variable "description" {
  description = "What this key protects. Shown in the console and in CloudTrail."
  type        = string
}

variable "service_principals" {
  description = <<-EOT
    AWS services permitted to use this key on your behalf, as ViaService values
    (e.g. "ssm.us-east-1.amazonaws.com"). Each entry narrows key use to calls
    made *through* that service, so a compromised principal cannot decrypt
    arbitrary ciphertext directly.
  EOT
  type        = list(string)
  default     = []
}

variable "administrator_arns" {
  description = "IAM principals allowed to administer (not use) the key. Usually the Terraform apply role."
  type        = list(string)
  default     = []
}

variable "deletion_window_in_days" {
  description = "Waiting period before a scheduled key deletion completes. 30 in production: deleting a key destroys every ciphertext it protects, irreversibly."
  type        = number
  default     = 30

  validation {
    condition     = var.deletion_window_in_days >= 7 && var.deletion_window_in_days <= 30
    error_message = "deletion_window_in_days must be between 7 and 30."
  }
}

variable "enable_key_rotation" {
  description = "Annual automatic rotation. Should never be false."
  type        = bool
  default     = true
}

variable "allow_cloudfront_decrypt" {
  description = "Let CloudFront (via Origin Access Control) decrypt objects in buckets encrypted with this key. Required to serve SSE-KMS objects through a CDN. Decrypt only — CloudFront never writes."
  type        = bool
  default     = false
}

variable "allow_cloudwatch_logs" {
  description = "Let CloudWatch Logs encrypt log groups in this account and region with this key. Required for any log group that sets kms_key_id."
  type        = bool
  default     = false
}

variable "allow_cloudwatch_alarms" {
  description = "Let CloudWatch alarms publish to SNS topics encrypted with this key."
  type        = bool
  default     = false
}
