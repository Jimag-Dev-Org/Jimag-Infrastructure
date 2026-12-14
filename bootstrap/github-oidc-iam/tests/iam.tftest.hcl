# Unit tests for the CI IAM split.
#
# No credentials and no API calls: the provider is configured with dummy static
# credentials and every check that would talk to AWS is skipped.
#
# aws_iam_policy_document is computed client-side by the provider, so with this
# setup the tests assert against the REAL rendered policy JSON. A blanket
# mock_provider cannot be used here -- it would stub that data source out and the
# tests would be asserting on a fixture rather than on the code.
#
# Every run block sets command = plan explicitly: the default is apply, which
# would create real infrastructure.

provider "aws" {
  region                      = "us-east-1"
  access_key                  = "mock-access-key"
  secret_key                  = "mock-secret-key"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
}

# The only two data sources that genuinely need AWS.
override_data {
  target = data.aws_caller_identity.current
  values = {
    account_id = "123456789012"
  }
}

override_data {
  target = data.aws_iam_openid_connect_provider.github
  values = {
    arn = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
  }
}

variables {
  hosted_zone_id = "Z0000000000000000000"
}

# The plan role is reachable from a pull request in a public repository, so it
# must never be able to change anything.
run "plan_role_is_read_only" {
  command = plan

  assert {
    condition = alltrue([
      for s in jsondecode(data.aws_iam_policy_document.tf_plan_state.json).Statement :
      alltrue([
        for a in flatten([s.Action]) :
        !can(regex("^s3:(PutBucket|DeleteBucket|PutObjectAcl)", a))
      ])
    ])
    error_message = "The plan role's state policy grants a bucket-level write action."
  }

  # Lock write is the single permitted write, and only against *.tflock.
  assert {
    condition = alltrue([
      for s in jsondecode(data.aws_iam_policy_document.tf_plan_state.json).Statement :
      s.Sid != "TakeAndReleaseStateLock" || alltrue([
        for r in flatten([s.Resource]) :
        endswith(r, "*.tflock")
      ])
    ])
    error_message = "The plan role can write state objects other than the lock file."
  }
}

# Write access must not be reachable from a pull request. This is the single
# most important assertion in the file.
run "apply_role_is_not_reachable_from_a_pull_request" {
  command = plan

  assert {
    condition = alltrue([
      for s in jsondecode(data.aws_iam_policy_document.github_assume_role["apply"].json).Statement :
      alltrue([
        for c in s.Condition.StringLike["token.actions.githubusercontent.com:sub"] :
        !endswith(c, ":pull_request")
      ])
    ])
    error_message = "The apply role trusts a pull_request subject."
  }
}

# Application repositories must not be able to run Terraform.
run "app_repos_cannot_assume_terraform_roles" {
  command = plan

  assert {
    condition = alltrue([
      for role in ["plan", "apply"] :
      alltrue([
        for s in jsondecode(data.aws_iam_policy_document.github_assume_role[role].json).Statement :
        alltrue([
          for c in s.Condition.StringLike["token.actions.githubusercontent.com:sub"] :
          !can(regex("inventory-svc|car-website-frontend|Jimag-GitOps", c))
        ])
      ])
    ])
    error_message = "A non-infrastructure repository can assume a Terraform role."
  }
}

# Creating a role without the boundary is privilege escalation with extra steps.
run "role_creation_requires_the_permissions_boundary" {
  command = plan

  assert {
    condition = anytrue([
      for s in jsondecode(data.aws_iam_policy_document.tf_apply_identity.json).Statement :
      s.Sid == "CreateBoundedRolesOnly" &&
      can(s.Condition.StringEquals["iam:PermissionsBoundary"])
    ])
    error_message = "iam:CreateRole is allowed without requiring the workload permissions boundary."
  }
}

# Terraform must never learn a secret value, because state stores it in plaintext.
run "guardrails_deny_reading_secret_values" {
  command = plan

  assert {
    condition = anytrue([
      for s in jsondecode(data.aws_iam_policy_document.ci_guardrails.json).Statement :
      s.Effect == "Deny" && contains(
        flatten([s.Action]),
        "secretsmanager:GetSecretValue"
      )
    ])
    error_message = "secretsmanager:GetSecretValue is not denied by the guardrail policy."
  }
}

run "guardrails_deny_iam_user_creation" {
  command = plan

  assert {
    condition = anytrue([
      for s in jsondecode(data.aws_iam_policy_document.ci_guardrails.json).Statement :
      s.Effect == "Deny" && contains(
        flatten([s.Action]),
        "iam:CreateUser"
      )
    ])
    error_message = "iam:CreateUser is not denied by the guardrail policy."
  }
}

# A required variable with no default must fail loudly rather than silently
# producing a broken configuration.
# A malformed zone ID must fail loudly at plan, not silently produce a policy
# scoped to a zone that does not exist.
run "hosted_zone_id_must_be_a_real_zone_id" {
  command = plan

  variables {
    hosted_zone_id = "not-a-zone-id"
  }

  expect_failures = [var.hosted_zone_id]
}

# The apply role can manage its own budgets but not any budget in the account.
run "apply_role_budgets_are_scoped_to_the_prefix" {
  command = plan

  assert {
    # anytrue, not alltrue: an empty match must fail, not pass vacuously.
    condition = anytrue([
      for s in jsondecode(data.aws_iam_policy_document.tf_apply_cost.json).Statement :
      s.Sid == "ManagePlatformBudgets" && endswith(s.Resource, ":budget/jimag-*")
    ])
    error_message = "The apply role can modify budgets outside the jimag- prefix."
  }
}

# CI could create keys only by tagging them as ours, so it can never mint an
# untagged key it then can't see, and can't touch keys outside the project.
run "apply_role_kms_is_scoped_by_project_tag" {
  command = plan

  assert {
    condition = anytrue([
      for s in jsondecode(data.aws_iam_policy_document.tf_apply_keys_edge.json).Statement :
      s.Sid == "CreateTaggedKeys" && s.Condition.StringEquals["aws:RequestTag/Project"] == "jimag-autos"
    ])
    error_message = "kms:CreateKey is not conditioned on the Project tag."
  }

  assert {
    condition = anytrue([
      for s in jsondecode(data.aws_iam_policy_document.tf_apply_keys_edge.json).Statement :
      s.Sid == "ManageProjectKeys" && s.Condition.StringEquals["aws:ResourceTag/Project"] == "jimag-autos"
    ])
    error_message = "KMS key management is not scoped to project-tagged keys."
  }
}

# This drifted once: the workflow applied prod as "prod-us-east-1" while the
# role trusted only "prod", so every prod apply would have been refused by STS.
run "apply_role_trusts_every_environment_the_workflow_can_target" {
  command = plan

  # ["true"], not ["on"]: yamldecode follows YAML 1.1, where a bare `on` key
  # is the boolean true.
  # The destroy workflow runs in destroy-<env>, a separate Environment so a
  # teardown needs its own approval. It is checked the same way: it once
  # pointed at an Environment the role did not trust.
  assert {
    condition = toset(var.apply_environments) == setunion(
      toset(yamldecode(file("../../.github/workflows/terraform.yml"))["true"]["workflow_dispatch"]["inputs"]["environment"]["options"]),
      toset([for e in yamldecode(file("../../.github/workflows/infra-destroy-dev.yml"))["true"]["workflow_dispatch"]["inputs"]["environment"]["options"] : "destroy-${e}"]),
    )
    error_message = "apply_environments must equal the apply workflow's environments plus destroy-<env> for each destroy workflow choice. The apply role would refuse the missing ones."
  }
}
