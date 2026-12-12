output "certificate_arn" {
  description = "Validated certificate ARN. Referenced by the ALB Ingress annotation in Jimag-GitOps."

  # From the validation resource, not the certificate: same ARN, but consumers
  # then wait until it is actually issued.
  value = aws_acm_certificate_validation.this.certificate_arn
}

output "domain_name" {
  description = "Primary domain on the certificate."
  value       = aws_acm_certificate.this.domain_name
}
