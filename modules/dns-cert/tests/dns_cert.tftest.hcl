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
  hosted_zone_id            = "Z05067623G61ZUKC90K09"
  domain_name               = "jimagcars.com"
  subject_alternative_names = ["www.jimagcars.com"]
}

run "certificate_uses_dns_validation" {
  command = plan

  assert {
    condition     = aws_acm_certificate.this.validation_method == "DNS"
    error_message = "Certificate is not DNS validated. Email validation cannot be automated."
  }

  assert {
    condition     = contains(aws_acm_certificate.this.subject_alternative_names, "www.jimagcars.com")
    error_message = "SANs were not applied to the certificate."
  }
}

# The validation records are a for_each over domain_validation_options, which is
# computed, so the records themselves cannot be asserted at plan time. What is
# checkable here is the certificate's own configuration; the wiring between
# certificate, records and validation is covered by the Phase 5 apply.
run "certificate_is_named_and_scoped_correctly" {
  command = plan

  assert {
    condition     = aws_acm_certificate.this.domain_name == var.domain_name
    error_message = "Certificate domain does not match the input."
  }

  # ACM folds the primary domain into the SAN list, so the counts differ by
  # design. What matters is that every requested name is present.
  assert {
    condition = alltrue([
      for n in var.subject_alternative_names :
      contains(aws_acm_certificate.this.subject_alternative_names, n)
    ])
    error_message = "A requested SAN is missing from the certificate."
  }
}
