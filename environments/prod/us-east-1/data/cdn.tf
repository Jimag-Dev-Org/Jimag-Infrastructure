# CloudFront in front of the private images bucket. Browsers only ever see
# images_domain_name; the bucket policy allows reads from this distribution
# alone (OAC), and the KMS key lets CloudFront decrypt.
#
# CloudFront certificates must be in us-east-1, which is this root's region.

data "aws_ssm_parameter" "cdn_hosted_zone_id" {
  count = var.images_domain_name == null ? 0 : 1
  name  = "/jimag/dns/hosted-zone-id"
}

module "images_certificate" {
  source = "../../../../modules/dns-cert"
  count  = var.images_domain_name == null ? 0 : 1

  hosted_zone_id = data.aws_ssm_parameter.cdn_hosted_zone_id[0].value
  domain_name    = var.images_domain_name
}

module "cdn" {
  source = "../../../../modules/cdn"
  count  = var.images_domain_name == null ? 0 : 1

  name_prefix                 = var.name_prefix
  bucket_id                   = module.data.images_bucket_id
  bucket_regional_domain_name = module.data.images_bucket_regional_domain_name
  aliases                     = [var.images_domain_name]
  certificate_arn             = module.images_certificate[0].certificate_arn
}

resource "aws_route53_record" "images" {
  for_each = var.images_domain_name == null ? toset([]) : toset(["A", "AAAA"])

  zone_id = data.aws_ssm_parameter.cdn_hosted_zone_id[0].value
  name    = var.images_domain_name
  type    = each.value

  alias {
    name                   = module.cdn[0].domain_name
    zone_id                = "Z2FDTNDATAQYW2" # CloudFront's fixed hosted zone
    evaluate_target_health = false
  }
}
