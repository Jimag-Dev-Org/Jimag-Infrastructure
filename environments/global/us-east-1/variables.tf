variable "aws_region" {
  description = "Region for this root. Route53 is global but the provider needs one."
  type        = string
  default     = "us-east-1"
}

variable "owner" {
  description = "Team accountable for these resources."
  type        = string
  default     = "platform"
}

variable "root_domain_name" {
  description = "Root domain. The hosted zone already exists and is read, never created."
  type        = string
  nullable    = false
}
