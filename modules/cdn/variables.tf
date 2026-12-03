variable "name_prefix" {
  description = "Prefix for resource names, e.g. jimag-prod."
  type        = string
  nullable    = false
}

variable "bucket_id" {
  description = "Images bucket name."
  type        = string
  nullable    = false
}

variable "bucket_regional_domain_name" {
  description = "Bucket regional domain, used as the CloudFront origin."
  type        = string
  nullable    = false
}

variable "kms_key_arn" {
  description = "CMK the bucket objects are encrypted with. CloudFront needs decrypt through S3."
  type        = string
  nullable    = false
}

variable "aliases" {
  description = "Custom domains, e.g. [\"images.jimagcars.com\"]. Requires certificate_arn."
  type        = list(string)
  default     = []
}

variable "certificate_arn" {
  description = <<-EOT
    ACM certificate for the aliases.

    Must be in us-east-1 regardless of where everything else lives — CloudFront
    is a global service and only reads certificates from that region.
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.certificate_arn == null || can(regex("^arn:aws[a-z-]*:acm:us-east-1:", var.certificate_arn))
    error_message = "CloudFront only accepts certificates from us-east-1."
  }
}

variable "price_class" {
  description = "Edge locations to use. PriceClass_100 is North America and Europe only."
  type        = string
  default     = "PriceClass_100"

  validation {
    condition     = contains(["PriceClass_100", "PriceClass_200", "PriceClass_All"], var.price_class)
    error_message = "price_class must be PriceClass_100, PriceClass_200 or PriceClass_All."
  }
}

variable "default_ttl" {
  description = "Default cache lifetime in seconds. Car images are immutable once uploaded, so this can be long."
  type        = number
  default     = 86400
}

variable "log_bucket_domain_name" {
  description = "Bucket for CloudFront access logs, or null to disable."
  type        = string
  default     = null
}
