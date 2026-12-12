variable "name" {
  description = "Repository name, e.g. jimag-dev-inventory-svc."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9._/-]*$", var.name))
    error_message = "ECR repository names must be lowercase and start with a letter or digit."
  }
}

variable "kms_key_arn" {
  description = "CMK used to encrypt images at rest. Required — the AWS-managed key gives no key policy and no attribution."
  type        = string
  nullable    = false

  # Catches the common slip of passing a key ID where an ARN is required. ECR
  # accepts an ID here and then fails at apply with an unhelpful message.
  validation {
    condition     = can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/", var.kms_key_arn))
    error_message = "kms_key_arn must be a full KMS key ARN, not a key ID or alias."
  }
}

variable "image_tag_mutability" {
  description = <<-EOT
    IMMUTABLE by default, and it should stay that way. See the README: mutable
    tags mean the image running in production can be replaced without any change
    in Git.
  EOT
  type        = string
  default     = "IMMUTABLE"

  validation {
    condition     = contains(["IMMUTABLE", "MUTABLE"], var.image_tag_mutability)
    error_message = "image_tag_mutability must be IMMUTABLE or MUTABLE."
  }
}

variable "mutability_exclusions" {
  description = "Tag wildcards exempt from immutability, e.g. [\"sha256-*\"] for cosign signatures. Image tags stay immutable."
  type        = list(string)
  default     = []
}

variable "untagged_image_expiry_days" {
  description = "Days before an untagged image is expired. Untagged images are layers orphaned by a re-push and cost money for nothing."
  type        = number
  default     = 7
}

variable "max_tagged_images" {
  description = "How many tagged images to retain. Old images are needed for rollback, so do not set this too low."
  type        = number
  default     = 50

  validation {
    condition     = var.max_tagged_images >= 10
    error_message = "Retain at least 10 images: fewer than that and a rollback target may already have been expired."
  }
}

variable "pull_principal_arns" {
  description = "IAM principals granted pull access via the repository policy. Node group roles typically pull via their own IAM policy instead, so this is usually empty."
  type        = list(string)
  default     = []
}
