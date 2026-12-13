# VPC, subnets, routing and egress for one environment in one region.

data "aws_availability_zones" "available" {
  state = "available"

  # Local and Wavelength zones appear here but can't host EKS nodes or NAT.
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, var.az_count)

  # Addressing is derived from vpc_cidr, never written literally. See README.
  #
  #   private  cidrsubnet(cidr, 2, 0..2)      /18 each on a /16
  #   public   cidrsubnet(cidr, 8, 192..194)  /24 each, carved from the last /18
  #
  # Private subnets are large because the VPC CNI assigns a VPC address per
  # pod, so pod density is bounded by subnet size.
  private_subnet_cidrs = [for i in range(var.az_count) : cidrsubnet(var.vpc_cidr, 2, i)]
  public_subnet_cidrs  = [for i in range(var.az_count) : cidrsubnet(var.vpc_cidr, 8, 192 + i)]

  # One NAT per AZ contains an AZ failure; sharing one makes that AZ a single
  # point of failure for all egress. Zero is for a standby region that runs no
  # compute — nothing needs to get out, so nothing is paid for.
  nat_gateway_count = !var.enable_nat_gateway ? 0 : (var.single_nat_gateway ? 1 : var.az_count)
}

resource "aws_vpc" "this" {
  cidr_block = var.vpc_cidr

  # Required by EKS: nodes and pods resolve internal service names, and the
  # kubelet registers using its private DNS name.
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.name_prefix}-vpc"
  }
}

# The default SG can't be deleted, so strip its rules. Anything that lands on
# it then fails closed rather than being silently open.
resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = "${var.name_prefix}-default-do-not-use"
  }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = "${var.name_prefix}-igw"
  }
}

# ---------------------------------------------------------------------------
# Subnets
# ---------------------------------------------------------------------------

resource "aws_subnet" "public" {
  count = var.az_count

  vpc_id            = aws_vpc.this.id
  cidr_block        = local.public_subnet_cidrs[count.index]
  availability_zone = local.azs[count.index]

  # Public means "routes to an IGW", not "everything gets a public address".
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.name_prefix}-public-${local.azs[count.index]}"

    # How the load balancer controller discovers subnets for a public ALB.
    "kubernetes.io/role/elb" = "1"

    # "shared" so a cluster teardown won't try to delete the subnet.
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  }
}

resource "aws_subnet" "private" {
  count = var.az_count

  vpc_id            = aws_vpc.this.id
  cidr_block        = local.private_subnet_cidrs[count.index]
  availability_zone = local.azs[count.index]

  tags = {
    Name = "${var.name_prefix}-private-${local.azs[count.index]}"

    # The equivalent tag for internal load balancers.
    "kubernetes.io/role/internal-elb"           = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"

    # How Karpenter finds where to place nodes. Missing, it reports that no
    # subnets matched rather than that a tag is absent.
    "karpenter.sh/discovery" = var.cluster_name
  }
}

# ---------------------------------------------------------------------------
# Egress
# ---------------------------------------------------------------------------

resource "aws_eip" "nat" {
  count = local.nat_gateway_count

  domain = "vpc"

  tags = {
    Name = "${var.name_prefix}-nat-${count.index}"
  }

  # Without this a destroy can strand the EIP.
  depends_on = [aws_internet_gateway.this]
}

resource "aws_nat_gateway" "this" {
  count = local.nat_gateway_count

  allocation_id = aws_eip.nat[count.index].id

  # NAT lives in a public subnet and serves private ones. In a private subnet
  # it would have no route out.
  subnet_id = aws_subnet.public[count.index].id

  tags = {
    Name = "${var.name_prefix}-nat-${local.azs[count.index]}"
  }

  depends_on = [aws_internet_gateway.this]
}

# ---------------------------------------------------------------------------
# Routing
# ---------------------------------------------------------------------------

# One public route table serves every public subnet: they all reach the internet
# the same way, through the one internet gateway.
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = "${var.name_prefix}-public"
  }
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  count = var.az_count

  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# One route table per private subnet, so each points at the NAT in its own AZ.
resource "aws_route_table" "private" {
  count = var.az_count

  vpc_id = aws_vpc.this.id

  tags = {
    Name = "${var.name_prefix}-private-${local.azs[count.index]}"
  }
}

resource "aws_route" "private_nat" {
  # No NAT, no default route: private subnets then reach only the VPC and its
  # endpoints, which is exactly what a standby region should be able to do.
  count = var.enable_nat_gateway ? var.az_count : 0

  route_table_id         = aws_route_table.private[count.index].id
  destination_cidr_block = "0.0.0.0/0"

  # With one NAT, every table points at it. With NAT per AZ, each table points
  # at its own zone's gateway.
  nat_gateway_id = var.single_nat_gateway ? aws_nat_gateway.this[0].id : aws_nat_gateway.this[count.index].id
}

resource "aws_route_table_association" "private" {
  count = var.az_count

  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private[count.index].id
}

# ---------------------------------------------------------------------------
# VPC endpoints
# ---------------------------------------------------------------------------

#
# Endpoints are not about encryption — calls to AWS APIs are TLS either way.
# They buy three things: AWS API traffic never takes the internet path, an
# endpoint *policy* can constrain what may be reached through it, and a subnet
# can lose its NAT route without losing AWS.
#
# They do NOT remove the need for NAT here: platform Helm charts and images
# come from GitHub Pages, quay.io and other public registries. Closing that
# path needs ECR pull-through caches plus a domain-allowlist firewall.

data "aws_region" "current" {}

data "aws_caller_identity" "current" {}

locals {
  region = data.aws_region.current.region

  # Buckets outside this account that nodes legitimately read through the S3
  # endpoint. Both are AWS-documented:
  #   - ECR stores image layers in an AWS-owned bucket. Block it and every
  #     image pull fails with a layer download error, not a policy error.
  #   - Amazon Linux package repositories, for anything a node installs.
  aws_owned_bucket_arns = [
    "arn:aws:s3:::prod-${local.region}-starport-layer-bucket/*",
    "arn:aws:s3:::al2023-repos-${local.region}-de612dc2/*",
    "arn:aws:s3:::amazonlinux-2-repos-${local.region}/*",
  ]
}

# The data-exfiltration control. Without a policy, a compromised pod can
# `aws s3 cp` the database dump to a bucket the attacker owns, and it leaves
# through this endpoint looking like ordinary S3 traffic. With it, only this
# account's buckets (plus the AWS-owned ones above) are reachable.
data "aws_iam_policy_document" "s3_endpoint" {
  statement {
    sid       = "OwnAccountBucketsOnly"
    effect    = "Allow"
    actions   = ["s3:*"]
    resources = ["*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }

  statement {
    sid       = "AwsOwnedAndApprovedBuckets"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = concat(local.aws_owned_bucket_arns, var.s3_endpoint_external_bucket_arns)

    principals {
      type        = "*"
      identifiers = ["*"]
    }
  }
}

# Free, and keeps S3 traffic off the NAT gateway, where it is billed per GB.
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${local.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = aws_route_table.private[*].id

  # null leaves AWS's default full-access policy in place.
  policy = var.restrict_s3_endpoint ? data.aws_iam_policy_document.s3_endpoint.json : null

  tags = {
    Name = "${var.name_prefix}-s3"
  }
}

# Interface endpoints are ENIs in each private subnet, reached over HTTPS. With
# private DNS on, the normal service hostname (sts.us-east-1.amazonaws.com)
# resolves to them, so no client configuration changes.
resource "aws_security_group" "endpoints" {
  #checkov:skip=CKV2_AWS_5:Attached to every interface endpoint via security_group_ids below; checkov does not follow the count index.
  count = length(var.interface_endpoints) > 0 ? 1 : 0

  name        = "${var.name_prefix}-vpc-endpoints"
  description = "HTTPS from inside the VPC to interface endpoints."
  vpc_id      = aws_vpc.this.id

  tags = {
    Name = "${var.name_prefix}-vpc-endpoints"
  }
}

resource "aws_vpc_security_group_ingress_rule" "endpoints_https" {
  count = length(var.interface_endpoints) > 0 ? 1 : 0

  security_group_id = aws_security_group.endpoints[0].id
  description       = "HTTPS from anything in the VPC."
  cidr_ipv4         = aws_vpc.this.cidr_block
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

# Interface endpoint policies are left at AWS's default on purpose. The obvious
# perimeter condition, aws:PrincipalAccount, is absent on the one call IRSA
# depends on — sts:AssumeRoleWithWebIdentity is unauthenticated by design — and
# resource-less calls such as ecr:GetAuthorizationToken carry no
# aws:ResourceAccount. A blanket policy would break pod identity and image
# pulls. Per-service policies are possible, but only proven against a live
# cluster. See docs/known-gaps.md.
resource "aws_vpc_endpoint" "interface" {
  for_each = toset(var.interface_endpoints)

  vpc_id              = aws_vpc.this.id
  service_name        = "com.amazonaws.${local.region}.${each.key}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = aws_subnet.private[*].id
  security_group_ids  = [aws_security_group.endpoints[0].id]
  private_dns_enabled = true

  tags = {
    Name = "${var.name_prefix}-${replace(each.key, ".", "-")}"
  }
}

# ---------------------------------------------------------------------------
# Flow logs
# ---------------------------------------------------------------------------

resource "aws_cloudwatch_log_group" "flow_logs" {
  #checkov:skip=CKV_AWS_338:Retention is var.flow_log_retention_days, set per environment (14 dev, 90 prod). A one-year floor is a compliance default this platform has no requirement for.
  count = var.enable_flow_logs ? 1 : 0

  name              = "/aws/vpc/${var.name_prefix}"
  retention_in_days = var.flow_log_retention_days
  kms_key_id        = var.kms_key_arn
}

data "aws_iam_policy_document" "flow_logs_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "flow_logs" {
  statement {
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogGroups",
      "logs:DescribeLogStreams",
    ]
    resources = var.enable_flow_logs ? ["${aws_cloudwatch_log_group.flow_logs[0].arn}:*"] : ["*"]
  }
}

resource "aws_iam_role" "flow_logs" {
  count = var.enable_flow_logs ? 1 : 0

  name                 = "${var.name_prefix}-vpc-flow-logs"
  assume_role_policy   = data.aws_iam_policy_document.flow_logs_assume.json
  permissions_boundary = var.permissions_boundary_arn
}

resource "aws_iam_role_policy" "flow_logs" {
  count = var.enable_flow_logs ? 1 : 0

  name   = "${var.name_prefix}-vpc-flow-logs"
  role   = aws_iam_role.flow_logs[0].id
  policy = data.aws_iam_policy_document.flow_logs.json
}

resource "aws_flow_log" "this" {
  count = var.enable_flow_logs ? 1 : 0

  vpc_id          = aws_vpc.this.id
  traffic_type    = "ALL"
  iam_role_arn    = aws_iam_role.flow_logs[0].arn
  log_destination = aws_cloudwatch_log_group.flow_logs[0].arn

  tags = {
    Name = "${var.name_prefix}-flow-logs"
  }
}
