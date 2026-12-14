# The community EKS module is stubbed with override_module.
#
# Unit-testing a wrapper should not re-test the module it wraps: the EKS module
# has its own test suite, and driving its internals here needs a real STS
# response. What this module actually owns is the configuration passed in and
# the SSM parameters published out, and that is what is asserted below.

mock_provider "aws" {}

# The mock provider returns placeholder strings for policy documents, which IAM
# role validation rejects as "not a JSON object".
override_data {
  target = data.aws_iam_policy_document.ebs_csi_assume
  values = {
    json = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Allow\",\"Principal\":{\"Service\":\"pods.eks.amazonaws.com\"},\"Action\":[\"sts:AssumeRole\",\"sts:TagSession\"]}]}"
  }
}

override_module {
  target = module.eks
  outputs = {
    cluster_name                       = "jimag-test-eks"
    cluster_endpoint                   = "https://EXAMPLE.gr7.us-east-1.eks.amazonaws.com"
    cluster_certificate_authority_data = "LS0tLS1CRUdJTiBDRVJUSUZJQ0FURS0tLS0t"
    oidc_provider_arn                  = "arn:aws:iam::123456789012:oidc-provider/oidc.eks.us-east-1.amazonaws.com/id/EXAMPLE"
    cluster_oidc_issuer_url            = "https://oidc.eks.us-east-1.amazonaws.com/id/EXAMPLE"
    cluster_security_group_id          = "sg-0000000000000000a"
    node_security_group_id             = "sg-0000000000000000b"
  }
}

variables {
  name_prefix              = "jimag-test"
  vpc_id                   = "vpc-00000000000000000"
  private_subnet_ids       = ["subnet-0000000000000000a", "subnet-0000000000000000b", "subnet-0000000000000000c"]
  permissions_boundary_arn = "arn:aws:iam::123456789012:policy/jimag-workload-boundary"
  kms_key_arn              = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
}

run "control_plane_logging_covers_audit_and_auth" {
  command = plan

  # Without audit logs there is no record of who did what in the cluster.
  assert {
    condition     = contains(var.control_plane_log_types, "audit")
    error_message = "Audit logging is not enabled on the control plane."
  }

  assert {
    condition     = contains(var.control_plane_log_types, "authenticator")
    error_message = "Authenticator logging is not enabled."
  }
}

# The identity and gitops layers are separate roots and read these with data
# sources. A missing parameter breaks them with a confusing not-found error.
run "everything_downstream_layers_need_is_published" {
  command = plan

  assert {
    condition = alltrue([
      for k in [
        "/jimag-test/eks/cluster-name",
        "/jimag-test/eks/cluster-endpoint",
        "/jimag-test/eks/cluster-ca",
        "/jimag-test/eks/oidc-provider-arn",
        "/jimag-test/eks/oidc-issuer-url",
      ] : contains(keys(local.published), k)
    ])
    error_message = "A parameter the identity or gitops layer depends on is not published."
  }

  assert {
    condition     = alltrue([for p in aws_ssm_parameter.published : p.type == "SecureString"])
    error_message = "A published parameter is not SecureString."
  }
}

# min_size 0 is what makes a pilot-light DR region free to keep in code.
run "a_scaled_to_zero_node_group_is_valid" {
  command = plan

  variables {
    node_min_size     = 0
    node_desired_size = 0
    node_max_size     = 6
  }

  assert {
    condition     = var.node_min_size == 0
    error_message = "A zero-size node group was rejected; pilot-light DR depends on it."
  }
}

run "an_invalid_capacity_type_is_rejected" {
  command = plan

  variables {
    node_capacity_type = "RESERVED"
  }

  expect_failures = [var.node_capacity_type]
}
