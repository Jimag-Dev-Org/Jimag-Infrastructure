variable "hosted_zone_id" {
  description = "Existing Route53 hosted zone. Read with a data source by the caller and never managed as a resource."
  type        = string
  nullable    = false
}

variable "domain_name" {
  description = "Primary domain for the certificate, e.g. jimagcars.com or dev.jimagcars.com."
  type        = string
  nullable    = false
}

variable "subject_alternative_names" {
  description = "Additional names on the certificate, e.g. [\"www.jimagcars.com\"]."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Additional tags. Provider default_tags apply regardless."
  type        = map(string)
  default     = {}
}
