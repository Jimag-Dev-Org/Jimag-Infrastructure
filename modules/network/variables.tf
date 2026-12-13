variable "name_prefix" {
  description = "Prefix for every resource name, e.g. jimag-prod."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.name_prefix))
    error_message = "name_prefix must be lowercase kebab-case."
  }
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC. Every subnet is derived from this — see the README for the addressing scheme."
  type        = string
  default     = "10.0.0.0/16"

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0)) && tonumber(split("/", var.vpc_cidr)[1]) <= 18
    error_message = "vpc_cidr must be a valid CIDR of /18 or larger. EKS with the VPC CNI assigns an IP per pod and exhausts small ranges quickly."
  }
}

variable "az_count" {
  description = "Number of availability zones to span. 2 is the minimum for HA; 3 is the production default."
  type        = number
  default     = 3

  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "az_count must be 2 or 3. One AZ is not highly available; the addressing scheme allows at most 3."
  }
}

variable "single_nat_gateway" {
  description = <<-EOT
    Route all private subnets through one NAT gateway instead of one per AZ.

    Saves roughly $32/month per AZ avoided, and makes that AZ a single point of
    failure for all outbound traffic. Acceptable in dev, never in production.
  EOT
  type        = bool
  default     = false
}

variable "cluster_name" {
  description = "EKS cluster name. Used for the subnet tags that let AWS load balancer controllers discover subnets."
  type        = string
  nullable    = false
}

variable "flow_log_retention_days" {
  description = "CloudWatch retention for VPC flow logs."
  type        = number
  default     = 30
}

variable "enable_flow_logs" {
  description = "VPC flow logs. On by default: without them, 'what talked to what' is unanswerable after an incident."
  type        = bool
  default     = true
}

variable "kms_key_arn" {
  description = "CMK for the flow log group. Flow logs record who talked to what, which is exactly the data worth encrypting."
  type        = string
  default     = null
}

variable "enable_nat_gateway" {
  description = <<-EOT
    Create NAT gateways and the private default route.

    false is for a pilot-light standby region running no compute: no NAT
    gateways, no Elastic IPs, no public IPv4 charges, and private subnets that
    can reach only the VPC and its endpoints. Failover sets it back to true.
  EOT
  type        = bool
  default     = true
}

variable "interface_endpoints" {
  description = <<-EOT
    AWS services to reach through interface endpoints instead of NAT, as the
    suffix after com.amazonaws.<region>., e.g. ["sts", "ecr.api"].

    Each costs roughly $7.30/month per AZ. Empty means everything goes via NAT.
  EOT
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for s in var.interface_endpoints : can(regex("^[a-z0-9-]+(\\.[a-z0-9-]+)*$", s))])
    error_message = "interface_endpoints entries are service suffixes such as \"ecr.api\", not full service names."
  }

  validation {
    condition     = !contains(var.interface_endpoints, "s3")
    error_message = "S3 is always reached through the free gateway endpoint; an S3 interface endpoint would only add cost."
  }
}

variable "restrict_s3_endpoint" {
  description = "Limit the S3 gateway endpoint to this account's buckets plus AWS-owned ones ECR and Amazon Linux need. The exfiltration control — on by default."
  type        = bool
  default     = true
}

variable "s3_endpoint_external_bucket_arns" {
  description = "Extra object ARNs (arn:aws:s3:::bucket/*) outside this account that workloads may read through the S3 endpoint. Each one is an approved exception — say why in tfvars."
  type        = list(string)
  default     = []
}

variable "permissions_boundary_arn" {
  description = "Permissions boundary for the flow-logs role. CI can only create roles that carry the workload boundary, so this must be set when Terraform runs as the apply role."
  type        = string
  default     = null
}
