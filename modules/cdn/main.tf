# CloudFront in front of the car images bucket.
#
# Not only a performance feature. The bucket blocks all four forms of public
# access, so direct S3 object URLs return 403 — CloudFront with Origin Access
# Control is how the images become reachable without reopening the bucket.
#
# What it buys beyond that: edge caching, TLS on a custom domain, compression,
# and cheaper egress than serving from S3 directly.

# OAC replaced Origin Access Identity. It signs requests to S3 with SigV4, which
# is what allows the bucket to stay fully private AND to use SSE-KMS — OAI could
# not do the latter.
resource "aws_cloudfront_origin_access_control" "this" {
  name                              = "${var.name_prefix}-images"
  description                       = "Origin access for ${var.bucket_id}"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_cache_policy" "images" {
  name        = "${var.name_prefix}-images"
  comment     = "Long-lived cache for immutable car images"
  default_ttl = var.default_ttl
  min_ttl     = 0
  max_ttl     = 31536000

  parameters_in_cache_key_and_forwarded_to_origin {
    enable_accept_encoding_brotli = true
    enable_accept_encoding_gzip   = true

    # Nothing varies the response, so nothing belongs in the cache key. Every
    # extra key dimension multiplies the number of objects cached and lowers the
    # hit rate.
    cookies_config {
      cookie_behavior = "none"
    }
    headers_config {
      header_behavior = "none"
    }
    query_strings_config {
      query_string_behavior = "none"
    }
  }
}

resource "aws_cloudfront_response_headers_policy" "images" {
  name    = "${var.name_prefix}-images"
  comment = "Security headers for image responses"

  security_headers_config {
    content_type_options {
      override = true
    }
    frame_options {
      frame_option = "DENY"
      override     = true
    }
    referrer_policy {
      referrer_policy = "strict-origin-when-cross-origin"
      override        = true
    }
    strict_transport_security {
      access_control_max_age_sec = 31536000
      include_subdomains         = true
      preload                    = true
      override                   = true
    }
  }

  cors_config {
    access_control_allow_credentials = false
    access_control_allow_headers {
      items = ["*"]
    }
    access_control_allow_methods {
      items = ["GET", "HEAD"]
    }
    access_control_allow_origins {
      items = ["*"]
    }
    origin_override = true
  }
}

resource "aws_cloudfront_distribution" "this" {
  #checkov:skip=CKV_AWS_68:WAF on the CDN and ALB is the next milestone (v0.2.0 hardening). Images are static, read-only GETs; there is no input to attack here.
  #checkov:skip=CKV2_AWS_47:Same as CKV_AWS_68. The Log4j rule set comes with the WAF.
  #checkov:skip=CKV_AWS_305:An image CDN has no index page; every request names an object key.
  #checkov:skip=CKV_AWS_310:Origin failover to the replicated us-west-2 bucket belongs to the DR phase, with Route53 failover.
  #checkov:skip=CKV_AWS_374:No geographic business restriction exists. Blocking countries is a legal decision, not a default.
  enabled             = true
  is_ipv6_enabled     = true
  comment             = "${var.name_prefix} car images"
  default_root_object = ""
  price_class         = var.price_class
  aliases             = var.aliases

  origin {
    domain_name              = var.bucket_regional_domain_name
    origin_id                = "s3-${var.bucket_id}"
    origin_access_control_id = aws_cloudfront_origin_access_control.this.id
  }

  default_cache_behavior {
    target_origin_id       = "s3-${var.bucket_id}"
    viewer_protocol_policy = "redirect-to-https"
    compress               = true

    # Images are read-only from the edge. Uploads go directly to S3 through a
    # presigned URL, not through CloudFront.
    allowed_methods = ["GET", "HEAD", "OPTIONS"]
    cached_methods  = ["GET", "HEAD"]

    cache_policy_id            = aws_cloudfront_cache_policy.images.id
    response_headers_policy_id = aws_cloudfront_response_headers_policy.images.id
  }

  # A missing image should not be cached for a day. Five minutes is long enough
  # to absorb a hot 404 without making a just-uploaded image unreachable.
  custom_error_response {
    error_code            = 403
    response_code         = 404
    response_page_path    = "/404"
    error_caching_min_ttl = 300
  }

  custom_error_response {
    error_code            = 404
    error_caching_min_ttl = 300
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    # The default CloudFront certificate covers *.cloudfront.net only; a custom
    # alias needs its own certificate, from us-east-1.
    cloudfront_default_certificate = var.certificate_arn == null
    acm_certificate_arn            = var.certificate_arn
    ssl_support_method             = var.certificate_arn == null ? null : "sni-only"
    minimum_protocol_version       = var.certificate_arn == null ? "TLSv1" : "TLSv1.2_2021"
  }

  dynamic "logging_config" {
    for_each = var.log_bucket_domain_name == null ? [] : [1]
    content {
      bucket          = var.log_bucket_domain_name
      include_cookies = false
      prefix          = "${var.name_prefix}-images/"
    }
  }
}

# The bucket policy is NOT created here. A bucket has exactly one policy, and the
# data module already writes one to enforce TLS — a second aws_s3_bucket_policy
# would silently overwrite it. The data module takes this distribution's ARN and
# includes the CloudFront statement in the single policy it owns.
