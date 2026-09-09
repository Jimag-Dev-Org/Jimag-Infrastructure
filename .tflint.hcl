# tflint configuration for Jimag-Infrastructure.
# Runs without AWS credentials — all rules are static analysis.

tflint {
  required_version = ">= 0.55"
}

config {
  call_module_type = "local"
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

plugin "aws" {
  enabled = true
  version = "0.44.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
