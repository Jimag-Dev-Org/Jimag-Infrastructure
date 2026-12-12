# cdn

CloudFront in front of the car-images bucket.

Not only a performance feature. The bucket blocks all four forms of public
access, so direct S3 object URLs return 403 — this is how images become
reachable without reopening the bucket.

## Usage

The distribution takes the bucket's *name*, not the data module's output, so the
two modules have no cycle: the bucket policy needs the distribution ARN, and the
distribution would otherwise need the bucket.

```hcl
module "cdn" {
  source = "../../../../modules/cdn"

  name_prefix                 = var.name_prefix
  bucket_id                   = "${var.name_prefix}-car-images"
  bucket_regional_domain_name = "${var.name_prefix}-car-images.s3.${var.aws_region}.amazonaws.com"

  aliases         = ["images.jimagcars.com"]
  certificate_arn = local.us_east_1_certificate_arn
}

module "data" {
  # ...
  cloudfront_distribution_arn = module.cdn.distribution_arn
}
```

## Inputs

Required: `name_prefix`, `bucket_id`, `bucket_regional_domain_name`. The bucket's KMS key must set `allow_cloudfront_decrypt = true` (modules/kms) or every object returns 403.

| Name | Default |
|---|---|
| `aliases` | `[]` |
| `certificate_arn` | `null` |
| `price_class` | `PriceClass_100` |
| `default_ttl` | `86400` |
| `log_bucket_domain_name` | `null` |

## Outputs

`distribution_id`, `distribution_arn`, `domain_name`, `image_base_url`

`image_base_url` is what the application uses as `NEXT_PUBLIC_IMAGE_BASE`.

## Notes

- Origin Access Control, not the legacy Origin Access Identity. OAI cannot sign
  SigV4 and therefore cannot read SSE-KMS encrypted objects — which these are.
- The bucket policy is written by the **data** module, not here. A bucket has
  exactly one policy, and a second `aws_s3_bucket_policy` silently overwrites the
  first rather than merging.
- `certificate_arn` must be from **us-east-1** whatever region everything else is
  in. CloudFront is global and reads certificates only from there. Validated.
- Cookies and query strings are excluded from the cache key. Every extra
  dimension multiplies cached objects and lowers the hit rate.
- A 403 from S3 is rewritten to 404 and cached for 5 minutes — long enough to
  absorb a hot miss, short enough that a just-uploaded image isn't unreachable.
- Invalidation costs money beyond the free tier. Images are content-addressed by
  S3 key, so overwriting one is rare; prefer a new key to an invalidation.
