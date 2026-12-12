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

override_data {
  target = data.aws_partition.current
  values = { partition = "aws" }
}

variables {
  name_prefix              = "jimag-test"
  cluster_name             = "jimag-test-eks"
  oidc_provider_arn        = "arn:aws:iam::123456789012:oidc-provider/oidc.eks.us-east-1.amazonaws.com/id/EXAMPLE"
  oidc_issuer_url          = "https://oidc.eks.us-east-1.amazonaws.com/id/EXAMPLE"
  permissions_boundary_arn = "arn:aws:iam::123456789012:policy/jimag-workload-boundary"
}

# PassRole on a wildcard is how a controller becomes an administrator.
run "pass_role_is_scoped_to_the_node_role_only" {
  command = plan

  assert {
    condition = anytrue([
      for s in jsondecode(data.aws_iam_policy_document.controller.json).Statement :
      s.Sid == "PassNodeRole" &&
      !contains(flatten([s.Resource]), "*") &&
      s.Condition.StringEquals["iam:PassedToService"] == "ec2.amazonaws.com"
    ])
    error_message = "iam:PassRole is unscoped or not restricted to EC2."
  }
}

# Without the tag condition the controller could terminate any instance in the
# account, not just the ones it created for this cluster.
run "termination_is_confined_to_this_clusters_instances" {
  command = plan

  assert {
    condition = anytrue([
      for s in jsondecode(data.aws_iam_policy_document.controller.json).Statement :
      s.Sid == "TerminateOwnResources" &&
      can(s.Condition.StringEquals["ec2:ResourceTag/kubernetes.io/cluster/jimag-test-eks"])
    ])
    error_message = "The controller can terminate instances it does not own."
  }
}

run "controller_trust_is_bound_to_one_service_account" {
  command = plan

  assert {
    condition = anytrue([
      for s in jsondecode(data.aws_iam_policy_document.controller_assume.json).Statement :
      s.Condition.StringEquals["oidc.eks.us-east-1.amazonaws.com/id/EXAMPLE:sub"] == "system:serviceaccount:kube-system:karpenter"
    ])
    error_message = "The controller trust policy is not bound to the karpenter ServiceAccount."
  }
}

run "both_roles_carry_the_permissions_boundary" {
  command = plan

  assert {
    condition = (
      aws_iam_role.controller.permissions_boundary == var.permissions_boundary_arn &&
      aws_iam_role.node.permissions_boundary == var.permissions_boundary_arn
    )
    error_message = "A Karpenter role is missing the permissions boundary."
  }
}

# Nodes that launch but never join look like an EC2 problem, not an auth one.
run "nodes_get_an_eks_access_entry" {
  command = plan

  assert {
    condition     = aws_eks_access_entry.node.type == "EC2_LINUX"
    error_message = "Karpenter nodes have no access entry and will never join the cluster."
  }
}

# Without the interruption queue, a reclaimed spot node takes its pods with it
# instead of being drained.
run "interruption_queue_covers_every_event_source" {
  command = plan

  assert {
    condition     = length(aws_cloudwatch_event_rule.interruption) == 4
    error_message = "Not every interruption event source is wired to the queue."
  }

  assert {
    condition     = aws_sqs_queue.interruption.sqs_managed_sse_enabled == true
    error_message = "The interruption queue is unencrypted."
  }
}
