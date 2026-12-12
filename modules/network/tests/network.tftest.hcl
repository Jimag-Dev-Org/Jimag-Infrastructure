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
  target = data.aws_availability_zones.available
  values = {
    names = ["us-east-1a", "us-east-1b", "us-east-1c", "us-east-1d"]
  }
}

override_data {
  target = data.aws_region.current
  values = { region = "us-east-1" }
}

override_data {
  target = data.aws_caller_identity.current
  values = { account_id = "111122223333" }
}

variables {
  name_prefix  = "jimag-test"
  cluster_name = "jimag-test-eks"
}

# Addressing must be derived from vpc_cidr. A literal subnet block that ignores
# the variable is the classic way two environments silently overlap.
run "subnets_are_derived_from_the_vpc_cidr" {
  command = plan

  variables {
    vpc_cidr = "10.42.0.0/16"
    az_count = 3
  }

  assert {
    condition     = alltrue([for c in local.private_subnet_cidrs : cidrhost(c, 0) == cidrhost(cidrsubnet("10.42.0.0/16", 2, index(local.private_subnet_cidrs, c)), 0)])
    error_message = "Private subnets are not derived from vpc_cidr."
  }

  assert {
    condition     = alltrue([for c in local.public_subnet_cidrs : startswith(c, "10.42.")])
    error_message = "Public subnets do not fall inside vpc_cidr."
  }

  # Pod density is bounded by private subnet size.
  assert {
    condition     = alltrue([for c in local.private_subnet_cidrs : tonumber(split("/", c)[1]) <= 18])
    error_message = "Private subnets are smaller than /18; the VPC CNI will exhaust addresses."
  }
}

run "production_defaults_are_highly_available" {
  command = plan

  assert {
    condition     = var.az_count == 3
    error_message = "Default az_count is not 3."
  }

  assert {
    condition     = var.single_nat_gateway == false
    error_message = "Default is a shared NAT gateway, which makes one AZ a single point of failure for all egress."
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 3
    error_message = "Expected one NAT gateway per AZ by default."
  }
}

# Sharing a NAT is a cost decision for dev only, and it must still route.
run "single_nat_still_routes_every_private_subnet" {
  command = plan

  variables {
    single_nat_gateway = true
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 1
    error_message = "single_nat_gateway did not collapse to one gateway."
  }

  assert {
    condition     = length(aws_route.private_nat) == 3
    error_message = "Not every private subnet has a default route."
  }
}

# Load balancer controllers discover subnets by tag. Missing tags fail at
# runtime with an error that does not mention tags.
run "subnets_carry_the_load_balancer_discovery_tags" {
  command = plan

  assert {
    condition     = alltrue([for s in aws_subnet.public : s.tags["kubernetes.io/role/elb"] == "1"])
    error_message = "Public subnets are missing kubernetes.io/role/elb."
  }

  assert {
    condition     = alltrue([for s in aws_subnet.private : s.tags["kubernetes.io/role/internal-elb"] == "1"])
    error_message = "Private subnets are missing kubernetes.io/role/internal-elb."
  }
}

run "security_defaults_hold" {
  command = plan

  assert {
    condition     = alltrue([for s in aws_subnet.public : s.map_public_ip_on_launch == false])
    error_message = "Public subnets auto-assign public IPs."
  }

  assert {
    condition     = aws_vpc.this.enable_dns_hostnames == true && aws_vpc.this.enable_dns_support == true
    error_message = "DNS support is required by EKS."
  }

  assert {
    condition     = length(aws_flow_log.this) == 1
    error_message = "Flow logs are not enabled by default."
  }
}

run "a_single_az_is_rejected" {
  command = plan

  variables {
    az_count = 1
  }

  expect_failures = [var.az_count]
}

run "a_vpc_cidr_too_small_for_eks_is_rejected" {
  command = plan

  variables {
    vpc_cidr = "10.0.0.0/24"
  }

  expect_failures = [var.vpc_cidr]
}

# A pilot-light standby runs no compute, so it must cost nothing in egress:
# no NAT gateways, no Elastic IPs, and no default route out.
run "standby_region_has_no_egress" {
  command = plan

  variables {
    enable_nat_gateway = false
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 0 && length(aws_eip.nat) == 0
    error_message = "enable_nat_gateway = false still creates NAT gateways or Elastic IPs."
  }

  assert {
    condition     = length(aws_route.private_nat) == 0
    error_message = "Private subnets still have a default route with NAT disabled."
  }

  # The S3 gateway endpoint is free and must survive, or a failover starts
  # with no path to S3 at all.
  assert {
    condition     = aws_vpc_endpoint.s3.vpc_endpoint_type == "Gateway"
    error_message = "The S3 gateway endpoint disappeared with NAT."
  }
}

# The exfiltration control is a security default, not an opt-in.
run "s3_endpoint_is_locked_to_this_account_by_default" {
  command = plan

  assert {
    condition     = strcontains(aws_vpc_endpoint.s3.policy, "aws:ResourceAccount") && strcontains(aws_vpc_endpoint.s3.policy, "111122223333")
    error_message = "The S3 endpoint policy does not restrict access to this account's buckets."
  }

  # Without the ECR layer bucket every image pull fails.
  assert {
    condition     = strcontains(aws_vpc_endpoint.s3.policy, "prod-us-east-1-starport-layer-bucket")
    error_message = "The S3 endpoint policy blocks ECR image layers."
  }
}

run "interface_endpoints_are_private_and_https_only" {
  command = plan

  variables {
    interface_endpoints = ["sts", "ecr.api"]
  }

  assert {
    condition     = length(aws_vpc_endpoint.interface) == 2
    error_message = "Expected one interface endpoint per listed service."
  }

  assert {
    condition     = alltrue([for e in aws_vpc_endpoint.interface : e.private_dns_enabled])
    error_message = "Private DNS is off; clients would still resolve the public endpoint."
  }

  assert {
    condition     = aws_vpc_security_group_ingress_rule.endpoints_https[0].from_port == 443 && aws_vpc_security_group_ingress_rule.endpoints_https[0].to_port == 443
    error_message = "The endpoint security group allows more than HTTPS."
  }

  assert {
    condition     = aws_vpc_endpoint.interface["ecr.api"].service_name == "com.amazonaws.us-east-1.ecr.api"
    error_message = "Service names are not built from the region."
  }
}

run "no_endpoint_security_group_without_endpoints" {
  command = plan

  assert {
    condition     = length(aws_security_group.endpoints) == 0
    error_message = "An endpoint security group exists with no endpoints to attach it to."
  }
}

run "an_s3_interface_endpoint_is_rejected" {
  command = plan

  variables {
    interface_endpoints = ["s3"]
  }

  expect_failures = [var.interface_endpoints]
}
