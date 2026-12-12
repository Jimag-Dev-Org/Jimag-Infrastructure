provider "aws" {
  region = var.aws_region

  # Every resource in this root is tagged from here rather than per-resource,
  # so a new resource cannot be added untagged.
  default_tags {
    tags = {
      Project     = "jimag-autos"
      Environment = "global"
      Region      = var.aws_region
      ManagedBy   = "terraform"
      Owner       = var.owner
    }
  }
}
