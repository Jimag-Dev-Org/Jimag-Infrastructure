# ACM certificate, DNS-validated against an existing hosted zone.
#
# Certificates are regional, so each prod region needs its own, both validated
# against the same zone. Hence environment/region level rather than global/.

resource "aws_acm_certificate" "this" {
  domain_name               = var.domain_name
  subject_alternative_names = var.subject_alternative_names
  validation_method         = "DNS"

  tags = merge(var.tags, {
    Name = var.domain_name
  })

  # A SAN change forces a new certificate, which must exist before the old one
  # is removed from the load balancer.
  lifecycle {
    create_before_destroy = true
  }
}

# One record per distinct name. The for_each deduplicates, since a wildcard and
# its apex can share a validation record.
resource "aws_route53_record" "validation" {
  for_each = {
    for option in aws_acm_certificate.this.domain_validation_options :
    option.domain_name => {
      name   = option.resource_record_name
      record = option.resource_record_value
      type   = option.resource_record_type
    }
  }

  zone_id = var.hosted_zone_id
  name    = each.value.name
  type    = each.value.type
  records = [each.value.record]
  ttl     = 60

  # Without this a second apply fails on an existing record.
  allow_overwrite = true
}

# Blocks until ACM issues the certificate, so nothing references one still in
# PENDING_VALIDATION.
resource "aws_acm_certificate_validation" "this" {
  certificate_arn         = aws_acm_certificate.this.arn
  validation_record_fqdns = [for r in aws_route53_record.validation : r.fqdn]
}
