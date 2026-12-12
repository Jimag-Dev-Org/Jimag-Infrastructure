provider "aws" {
  region = var.aws_region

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
