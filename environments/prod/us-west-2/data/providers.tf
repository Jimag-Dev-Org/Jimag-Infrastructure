provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "jimag-autos"
      Environment = var.environment
      Region      = var.aws_region
      ManagedBy   = "terraform"
      Owner       = var.owner
    }
  }
}

# The paired region, for cross-region DR wiring.
#
# Primary reads DR's KMS key ARN (replication must name a key in the destination
# region); DR reads primary's database ARN (to replicate from it). Both reads are
# conditional, so this provider is configured but unused in dev.
provider "aws" {
  alias  = "peer"
  region = var.peer_region

  default_tags {
    tags = {
      Project     = "jimag-autos"
      Environment = var.environment
      Region      = var.peer_region
      ManagedBy   = "terraform"
      Owner       = var.owner
    }
  }
}
