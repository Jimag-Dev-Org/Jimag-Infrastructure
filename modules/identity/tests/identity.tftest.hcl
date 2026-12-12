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

override_data {
  target = data.aws_region.current
  values = { region = "us-east-1" }
}

variables {
  name_prefix              = "jimag-test"
  cluster_name             = "jimag-test-eks"
  oidc_provider_arn        = "arn:aws:iam::123456789012:oidc-provider/oidc.eks.us-east-1.amazonaws.com/id/EXAMPLED539D4633E53DE1B716D3041E"
  oidc_issuer_url          = "https://oidc.eks.us-east-1.amazonaws.com/id/EXAMPLED539D4633E53DE1B716D3041E"
  permissions_boundary_arn = "arn:aws:iam::123456789012:policy/jimag-workload-boundary"
  images_bucket_arn        = "arn:aws:s3:::jimag-test-car-images"
  db_instance_arn          = "arn:aws:rds:us-east-1:123456789012:db:jimag-test-inventory-db"
  ssm_parameter_prefix     = "/jimag-test"
  workload_log_group_arn   = "arn:aws:logs:us-east-1:123456789012:log-group:/aws/eks/jimag-test/workloads"
  kms_key_arn              = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
}

# Without an exact `sub` condition, ANY pod in the cluster can assume the role.
# This is the assertion that makes IRSA meaningful rather than decorative.
run "irsa_trust_is_bound_to_one_service_account" {
  command = plan

  assert {
    condition = alltrue([
      for k, doc in data.aws_iam_policy_document.irsa_assume :
      anytrue([
        for s in jsondecode(doc.json).Statement :
        can(s.Condition.StringEquals["oidc.eks.us-east-1.amazonaws.com/id/EXAMPLED539D4633E53DE1B716D3041E:sub"])
      ])
    ])
    error_message = "An IRSA trust policy has no sub condition, so any pod could assume it."
  }

  assert {
    condition = alltrue([
      for k, doc in data.aws_iam_policy_document.irsa_assume :
      anytrue([
        for s in jsondecode(doc.json).Statement :
        can(s.Condition.StringEquals["oidc.eks.us-east-1.amazonaws.com/id/EXAMPLED539D4633E53DE1B716D3041E:aud"])
      ])
    ])
    error_message = "An IRSA trust policy has no aud condition."
  }

  # No wildcards anywhere in a sub condition.
  assert {
    condition = alltrue([
      for k, doc in data.aws_iam_policy_document.irsa_assume :
      alltrue([
        for s in jsondecode(doc.json).Statement :
        alltrue([
          for v in flatten([try(s.Condition.StringEquals["oidc.eks.us-east-1.amazonaws.com/id/EXAMPLED539D4633E53DE1B716D3041E:sub"], [])]) :
          !strcontains(v, "*")
        ])
      ])
    ])
    error_message = "An IRSA sub condition contains a wildcard."
  }
}

# The CI apply role can only create roles that carry the boundary (ADR 0001).
# A role built here without one fails at apply with AccessDenied.
run "every_role_carries_the_permissions_boundary" {
  command = plan

  assert {
    condition     = aws_iam_role.external_secrets.permissions_boundary == var.permissions_boundary_arn
    error_message = "The External Secrets role has no permissions boundary."
  }

  assert {
    condition     = aws_iam_role.inventory_svc.permissions_boundary == var.permissions_boundary_arn
    error_message = "The inventory service role has no permissions boundary."
  }
}

# The issuer URL may arrive with or without a scheme; the condition keys must be
# built from the host and path either way.
run "issuer_url_scheme_is_tolerated" {
  command = plan

  variables {
    oidc_issuer_url = "oidc.eks.us-east-1.amazonaws.com/id/EXAMPLED539D4633E53DE1B716D3041E"
  }

  assert {
    condition     = !strcontains(local.oidc_host, "https://")
    error_message = "The OIDC host still contains a scheme."
  }
}

run "external_secrets_cannot_read_arbitrary_secrets" {
  command = plan

  assert {
    condition = anytrue([
      for s in jsondecode(data.aws_iam_policy_document.external_secrets.json).Statement :
      s.Sid == "ReadRdsManagedCredential" &&
      can(s.Condition.StringEquals["secretsmanager:ResourceTag/aws:rds:primaryDBInstanceArn"])
    ])
    error_message = "Secret reads are not confined to the credential tagged with this database instance."
  }

  # ListSecrets returns metadata only, but nothing else may use "*".
  assert {
    condition = alltrue([
      for s in jsondecode(data.aws_iam_policy_document.external_secrets.json).Statement :
      s.Sid == "DiscoverSecretsByTag" || !contains(flatten([s.Resource]), "*")
    ])
    error_message = "A non-discovery statement grants Resource \"*\"."
  }
}

run "inventory_service_is_confined_to_its_own_bucket" {
  command = plan

  assert {
    condition = alltrue([
      for s in jsondecode(data.aws_iam_policy_document.inventory_svc.json).Statement :
      alltrue([
        for r in flatten([s.Resource]) :
        startswith(r, var.images_bucket_arn) || startswith(r, "arn:aws:kms:")
      ])
    ])
    error_message = "The inventory service role reaches beyond its own bucket."
  }
}

# Dev has no ALB, so the role must not exist there.
run "alb_controller_role_is_production_only" {
  command = plan

  assert {
    condition     = length(aws_iam_role.alb_controller) == 0
    error_message = "The ALB controller role was created without enable_alb_controller."
  }
}

run "alb_controller_role_appears_when_enabled" {
  command = plan

  variables {
    enable_alb_controller = true
  }

  assert {
    condition     = length(aws_iam_role.alb_controller) == 1
    error_message = "enable_alb_controller did not create the role."
  }

  assert {
    condition     = aws_iam_role.alb_controller[0].permissions_boundary == var.permissions_boundary_arn
    error_message = "The ALB controller role has no permissions boundary."
  }
}

run "a_boundary_that_is_not_a_policy_arn_is_rejected" {
  command = plan

  variables {
    permissions_boundary_arn = "jimag-workload-boundary"
  }

  expect_failures = [var.permissions_boundary_arn]
}

# A log shipper that can create log groups will create them without retention or
# encryption, which is the opposite of why Terraform owns the group.
run "fluent_bit_cannot_create_log_groups" {
  command = plan

  assert {
    condition = alltrue([
      for s in jsondecode(data.aws_iam_policy_document.fluent_bit.json).Statement :
      !contains(flatten([s.Action]), "logs:CreateLogGroup")
    ])
    error_message = "Fluent Bit can create log groups, bypassing retention and encryption."
  }

  assert {
    condition = anytrue([
      for s in jsondecode(data.aws_iam_policy_document.fluent_bit.json).Statement :
      s.Sid == "WriteWorkloadLogs" && alltrue([
        for r in flatten([s.Resource]) : startswith(r, var.workload_log_group_arn)
      ])
    ])
    error_message = "Fluent Bit can write outside this environment's log group."
  }
}
