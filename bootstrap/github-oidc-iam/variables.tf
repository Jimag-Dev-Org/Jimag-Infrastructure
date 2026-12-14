variable "aws_region" {
  description = "AWS region for the bootstrap IAM resources."
  type        = string
  default     = "us-east-1"
}

variable "owner" {
  description = "Team or role accountable for these resources. Used in the Owner tag."
  type        = string
  default     = "platform"
}

variable "github_org" {
  description = "GitHub organisation that owns the repositories."
  type        = string
  default     = "Jimag-Dev-Org"
}

variable "infra_repo" {
  description = "Repository allowed to run Terraform. Only this repo may assume the plan or apply role."
  type        = string
  default     = "Jimag-Infrastructure"
}

variable "app_repos" {
  description = "Application repositories allowed to push images to ECR. These get no Terraform access."
  type        = list(string)
  default     = ["inventory-svc", "car-website-frontend"]
}

variable "apply_branches" {
  description = "Branches from which the apply role may be assumed. Should be the default branch only."
  type        = list(string)
  default     = ["main"]
}

variable "apply_environments" {
  description = <<-EOT
    GitHub Environments from which the apply role may be assumed. Using the
    environment subject rather than the branch subject means AWS write access is
    gated by the Environment's required-reviewer rule, not merely by which branch
    the workflow runs on.

    Must match the workflow_dispatch choices in .github/workflows/terraform.yml
    exactly; the OIDC subject carries the Environment name verbatim. destroy-dev
    is the Environment infra-destroy-dev.yml runs in, gated separately from
    applies so a teardown always needs its own approval.
  EOT
  type        = list(string)
  default     = ["global", "dev", "prod-us-east-1", "prod-us-west-2", "destroy-dev"]
}

variable "allowed_regions" {
  description = "Regions the apply role may act in. Narrows every wildcard action to these."
  type        = list(string)
  default     = ["us-east-1", "us-west-2"]
}

variable "state_bucket" {
  description = "S3 bucket holding Terraform state."
  type        = string
  default     = "jimag-terraform-state-dev"
}

variable "resource_prefix" {
  description = "Prefix every managed AWS resource shares. Scopes the apply role's permissions."
  type        = string
  default     = "jimag"
}

variable "hosted_zone_id" {
  description = "Route53 hosted zone for jimagcars.com. Scopes DNS write access for ACM validation."
  type        = string
  nullable    = false

  # A typo here would silently produce a policy scoped to a zone that does not
  # exist, and ACM validation would fail at apply with an opaque AccessDenied.
  validation {
    condition     = can(regex("^Z[A-Z0-9]{10,}$", var.hosted_zone_id))
    error_message = "hosted_zone_id must be a Route53 hosted zone ID, e.g. Z05067623G61ZUKC90K09."
  }
}
