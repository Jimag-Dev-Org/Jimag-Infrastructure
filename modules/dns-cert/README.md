# dns-cert

ACM certificate, DNS-validated against an existing Route53 hosted zone.

## Usage

```hcl
data "aws_route53_zone" "this" {
  zone_id = var.hosted_zone_id
}

module "cert" {
  source = "../../../../modules/dns-cert"

  hosted_zone_id            = data.aws_route53_zone.this.zone_id
  domain_name               = "jimagcars.com"
  subject_alternative_names = ["www.jimagcars.com"]
}
```

## Inputs

| Name | Type | Default | Required |
|---|---|---|---|
| `hosted_zone_id` | string | — | yes |
| `domain_name` | string | — | yes |
| `subject_alternative_names` | list(string) | `[]` | no |
| `tags` | map(string) | `{}` | no |

## Outputs

`certificate_arn`, `domain_name`

## Notes

- ACM certificates are regional. `prod/us-east-1` and `prod/us-west-2` each need
  their own, both validated against the same hosted zone. This is why the module
  sits at environment/region level rather than in `global/`.
- `certificate_arn` comes from the validation resource, not the certificate, so
  consumers wait until the certificate is actually issued rather than referencing
  one still in `PENDING_VALIDATION`.
- The hosted zone is read with a data source by the caller. Managing it as a
  resource would mean a destroy could change the domain's nameservers.
