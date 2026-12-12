terraform {
  backend "s3" {
    bucket       = "jimag-terraform-state-dev"
    key          = "environments/global/us-east-1/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}
