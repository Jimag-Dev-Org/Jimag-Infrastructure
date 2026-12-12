variable "name_prefix" {
  description = "Prefix for every role name, e.g. jimag-prod."
  type        = string
  nullable    = false
}

variable "cluster_name" {
  description = "EKS cluster name. Access entries are created against it."
  type        = string
  nullable    = false
}

variable "oidc_provider_arn" {
  description = "IAM OIDC provider ARN for the cluster. Published by the platform layer."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:oidc-provider/", var.oidc_provider_arn))
    error_message = "oidc_provider_arn must be an IAM OIDC provider ARN."
  }
}

variable "oidc_issuer_url" {
  description = "Cluster OIDC issuer URL, with or without the https:// prefix."
  type        = string
  nullable    = false
}

variable "permissions_boundary_arn" {
  description = <<-EOT
    Boundary applied to every role created here.

    Required, not optional: the CI apply role may only call iam:CreateRole when
    the request carries this exact boundary (see ADR 0001). Omitting it fails at
    apply with AccessDenied rather than producing an unbounded role.
  EOT
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:policy/", var.permissions_boundary_arn))
    error_message = "permissions_boundary_arn must be an IAM policy ARN."
  }
}

variable "images_bucket_arn" {
  description = "Car images bucket ARN, for the inventory service's S3 policy. Published by the data layer."
  type        = string
  nullable    = false
}

variable "db_instance_arn" {
  description = "RDS instance ARN. External Secrets is scoped to the credential tagged with it."
  type        = string
  nullable    = false
}

variable "ssm_parameter_prefix" {
  description = "Parameter path the cluster may read, e.g. /jimag-prod."
  type        = string
  nullable    = false
}

variable "kms_key_arn" {
  description = "CMK encrypting those parameters. External Secrets needs decrypt via SSM."
  type        = string
  nullable    = false
}

variable "workload_log_group_arn" {
  description = "CloudWatch log group Fluent Bit writes to. Published by the observability module."
  type        = string
  nullable    = false
}

variable "enable_alb_controller" {
  description = <<-EOT
    Create the IRSA role for the AWS Load Balancer Controller.

    Production only. Dev terminates TLS with cert-manager behind ingress-nginx
    and has no ALB, so the role would grant unused privilege.
  EOT
  type        = bool
  default     = false
}

variable "cluster_admin_principal_arns" {
  description = "IAM principals granted cluster-admin through an EKS access entry. The CI apply role, and nothing reachable from a pull request."
  type        = list(string)
  default     = []
}
