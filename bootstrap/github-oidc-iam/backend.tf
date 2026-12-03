terraform {
  required_version = ">= 1.10.0"

  backend "s3" {
    bucket       = "jimag-terraform-state-dev"
    key          = "bootstrap/github-oidc-iam.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}