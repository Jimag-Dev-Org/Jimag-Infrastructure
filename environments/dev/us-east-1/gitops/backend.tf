terraform {
  backend "s3" {
    bucket       = "jimag-terraform-state-dev"
    key          = "environments/dev/us-east-1/gitops/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}
