# Runs without credentials. aws_iam_policy_document is computed client-side, so
# the assertions below inspect the real rendered key policy.

provider "aws" {
  region                      = "us-east-1"
  access_key                  = "mock-access-key"
  secret_key                  = "mock-secret-key"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
}

override_data {
  target = data.aws_caller_identity.current
  values = { account_id = "123456789012" }
}

variables {
  name        = "jimag-test-platform"
  description = "test key"
  service_principals = [
    "ssm.us-east-1.amazonaws.com",
    "rds.us-east-1.amazonaws.com",
  ]
}

run "rotation_is_on_and_deletion_window_is_safe" {
  command = plan

  assert {
    condition     = aws_kms_key.this.enable_key_rotation == true
    error_message = "Key rotation is disabled."
  }

  assert {
    condition     = aws_kms_key.this.deletion_window_in_days >= 7
    error_message = "Deletion window is shorter than 7 days."
  }
}

# The use statement grants to Principal "*", so both conditions must be present.
# CallerAccount is the one that stops another AWS account using the key.
run "key_use_is_confined_to_this_account_and_named_services" {
  command = plan

  assert {
    condition = anytrue([
      for s in jsondecode(data.aws_iam_policy_document.key.json).Statement :
      s.Sid == "AllowUseViaNamedServices" &&
      can(s.Condition.StringEquals["kms:ViaService"]) &&
      can(s.Condition.StringEquals["kms:CallerAccount"])
    ])
    error_message = "Key use is not confined by both ViaService and CallerAccount."
  }
}

run "grants_are_limited_to_aws_resources" {
  command = plan

  assert {
    condition = anytrue([
      for s in jsondecode(data.aws_iam_policy_document.key.json).Statement :
      s.Sid == "AllowGrantsForPersistentResources" &&
      s.Condition.Bool["kms:GrantIsForAWSResource"] == "true"
    ])
    error_message = "CreateGrant is not limited to AWS resource grants."
  }
}

run "alias_name_must_be_kebab_case" {
  command = plan

  variables {
    name = "Jimag_Prod_Platform"
  }

  expect_failures = [var.name]
}

run "deletion_window_below_seven_days_is_rejected" {
  command = plan

  variables {
    deletion_window_in_days = 3
  }

  expect_failures = [var.deletion_window_in_days]
}

# CloudFront access is off unless asked for, and when on it can only decrypt,
# only for distributions in this account.
run "cloudfront_cannot_use_the_key_by_default" {
  command = plan

  assert {
    condition     = !strcontains(data.aws_iam_policy_document.key.json, "cloudfront.amazonaws.com")
    error_message = "CloudFront is granted key use without allow_cloudfront_decrypt."
  }
}

run "cloudfront_decrypt_is_scoped_to_this_account" {
  command = plan

  variables {
    allow_cloudfront_decrypt = true
  }

  assert {
    condition     = strcontains(data.aws_iam_policy_document.key.json, "AllowCloudFrontOacDecrypt") && strcontains(data.aws_iam_policy_document.key.json, "aws:SourceAccount")
    error_message = "The CloudFront statement is missing or not scoped to this account."
  }

  assert {
    condition     = length(regexall("kms:Encrypt|kms:GenerateDataKey", one([for s in jsondecode(data.aws_iam_policy_document.key.json).Statement : jsonencode(s) if s.Sid == "AllowCloudFrontOacDecrypt"]))) == 0
    error_message = "CloudFront can do more than decrypt."
  }
}
