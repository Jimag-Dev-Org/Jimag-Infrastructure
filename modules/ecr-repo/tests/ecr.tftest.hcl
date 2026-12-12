provider "aws" {
  region                      = "us-east-1"
  access_key                  = "mock-access-key"
  secret_key                  = "mock-secret-key"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
}

variables {
  name        = "jimag-test-inventory-svc"
  kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
}

# Security defaults: a repository created with no opinions must still be safe.
run "security_defaults_are_correct" {
  command = plan

  assert {
    condition     = aws_ecr_repository.this.image_tag_mutability == "IMMUTABLE"
    error_message = "Tags are mutable: a deployed tag could be overwritten with no commit."
  }

  assert {
    condition     = aws_ecr_repository.this.image_scanning_configuration[0].scan_on_push == true
    error_message = "scan_on_push is disabled."
  }

  assert {
    condition     = aws_ecr_repository.this.encryption_configuration[0].encryption_type == "KMS"
    error_message = "Repository is not KMS encrypted."
  }
}

run "lifecycle_policy_expires_untagged_and_caps_tagged" {
  command = plan

  assert {
    condition     = length(jsondecode(aws_ecr_lifecycle_policy.this.policy).rules) == 2
    error_message = "Expected exactly two lifecycle rules."
  }

  assert {
    condition = anytrue([
      for r in jsondecode(aws_ecr_lifecycle_policy.this.policy).rules :
      r.selection.tagStatus == "untagged" && r.action.type == "expire"
    ])
    error_message = "Untagged images are never expired."
  }
}

# A required variable with no default must fail loudly rather than produce an
# unencrypted repository.
run "a_key_id_is_rejected_where_an_arn_is_required" {
  command = plan

  variables {
    kms_key_arn = "00000000-0000-0000-0000-000000000000"
  }

  expect_failures = [var.kms_key_arn]
}

run "retention_below_ten_images_is_rejected" {
  command = plan

  variables {
    max_tagged_images = 3
  }

  expect_failures = [var.max_tagged_images]
}
