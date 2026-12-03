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
  name_prefix                 = "jimag-test"
  bucket_id                   = "jimag-test-car-images"
  bucket_regional_domain_name = "jimag-test-car-images.s3.us-east-1.amazonaws.com"
  kms_key_arn                 = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
}

# OAC rather than the legacy OAI. OAI cannot sign SigV4, so it cannot read
# SSE-KMS encrypted objects — which these are.
run "uses_origin_access_control_with_sigv4" {
  command = plan

  assert {
    condition     = aws_cloudfront_origin_access_control.this.signing_protocol == "sigv4"
    error_message = "Origin access is not signing with SigV4, so SSE-KMS objects will be unreadable."
  }

  assert {
    condition     = aws_cloudfront_origin_access_control.this.signing_behavior == "always"
    error_message = "Origin requests are not always signed."
  }
}

run "viewers_are_forced_onto_https" {
  command = plan

  assert {
    condition     = aws_cloudfront_distribution.this.default_cache_behavior[0].viewer_protocol_policy == "redirect-to-https"
    error_message = "Plain HTTP is served rather than redirected."
  }
}

# Uploads go straight to S3 with a presigned URL. A distribution that accepts
# PUT is a write path nobody intended.
run "distribution_is_read_only" {
  command = plan

  assert {
    condition = alltrue([
      for m in aws_cloudfront_distribution.this.default_cache_behavior[0].allowed_methods :
      contains(["GET", "HEAD", "OPTIONS"], m)
    ])
    error_message = "The distribution allows a write method."
  }
}

# Every extra cache-key dimension multiplies cached objects and lowers hit rate.
run "cache_key_has_no_unnecessary_dimensions" {
  command = plan

  assert {
    condition = (
      aws_cloudfront_cache_policy.images.parameters_in_cache_key_and_forwarded_to_origin[0].cookies_config[0].cookie_behavior == "none" &&
      aws_cloudfront_cache_policy.images.parameters_in_cache_key_and_forwarded_to_origin[0].query_strings_config[0].query_string_behavior == "none"
    )
    error_message = "Cookies or query strings are in the cache key, which will destroy the hit rate."
  }
}

# CloudFront reads certificates only from us-east-1, whatever region the rest of
# the environment lives in.
run "a_certificate_outside_us_east_1_is_rejected" {
  command = plan

  variables {
    certificate_arn = "arn:aws:acm:us-west-2:123456789012:certificate/abc"
    aliases         = ["images.jimagcars.com"]
  }

  expect_failures = [var.certificate_arn]
}

run "default_certificate_is_used_when_no_alias_is_set" {
  command = plan

  assert {
    condition     = aws_cloudfront_distribution.this.viewer_certificate[0].cloudfront_default_certificate == true
    error_message = "No alias was configured but the default certificate is not in use."
  }
}
