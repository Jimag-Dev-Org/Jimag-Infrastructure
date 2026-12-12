terraform {
  backend "s3" {
    bucket       = "jimag-terraform-state-dev"
    key          = "environments/prod/us-east-1/platform/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}
