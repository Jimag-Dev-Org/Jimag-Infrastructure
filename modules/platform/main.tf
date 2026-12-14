# EKS cluster, node group and addons.
#
# The one place this repository uses a community module. Node bootstrap, launch
# templates, addon ordering and the control-plane/node security group rules are
# subtle and expensive to get wrong; see docs/adr/0003-module-strategy.md.
#
# This layer installs nothing into the cluster. ArgoCD is the gitops layer's job,
# because the helm provider has to be configured from values this layer creates.

module "eks" {
  #checkov:skip=CKV_TF_1:Registry modules pin by version constraint and .terraform.lock.hcl. Commit-hash pinning applies to Git sources.
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 21.0"

  name               = "${var.name_prefix}-eks"
  kubernetes_version = var.kubernetes_version

  vpc_id     = var.vpc_id
  subnet_ids = var.private_subnet_ids

  endpoint_public_access       = var.endpoint_public_access
  endpoint_public_access_cidrs = var.endpoint_public_access_cidrs
  endpoint_private_access      = true

  # Envelope encryption for Kubernetes Secrets. Without it, secrets are stored
  # base64-encoded in etcd and nothing more.
  encryption_config = {
    provider_key_arn = var.kms_key_arn
    resources        = ["secrets"]
  }

  # The module creates its own key unless told not to. We already pass the
  # environment key above; a second one costs $1/month and needs alias
  # permissions outside the jimag-* namespace.
  create_kms_key = false

  enabled_log_types                      = var.control_plane_log_types
  cloudwatch_log_group_retention_in_days = var.control_plane_log_retention_days

  # before_compute means these are in place before nodes join. vpc-cni in
  # particular must exist first or nodes come up without pod networking.
  addons = {
    vpc-cni = {
      before_compute = true
    }
    eks-pod-identity-agent = {
      before_compute = true
    }
    coredns    = {}
    kube-proxy = {}

    # Without it, nothing can create an EBS volume: every PersistentVolumeClaim
    # (Prometheus, Grafana) stays Pending. The in-tree gp2 provisioner is gone.
    aws-ebs-csi-driver = {
      pod_identity_association = [{
        role_arn        = aws_iam_role.ebs_csi.arn
        service_account = "ebs-csi-controller-sa"
      }]
    }
  }

  eks_managed_node_groups = {
    default = {
      instance_types = var.node_instance_types
      capacity_type  = var.node_capacity_type

      min_size     = var.node_min_size
      max_size     = var.node_max_size
      desired_size = var.node_desired_size

      subnet_ids = var.private_subnet_ids

      iam_role_permissions_boundary = var.permissions_boundary_arn

      # The module's default name (default-eks-node-group-*) falls outside the
      # jimag-* prefix the apply role may create roles under.
      iam_role_name            = "${var.name_prefix}-eks-node"
      iam_role_use_name_prefix = false

      # Pulls happen through the node role; workloads use IRSA for everything
      # else.
      iam_role_additional_policies = {
        ecr_read = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
        ssm_core = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
      }

      labels = {
        "node.kubernetes.io/lifecycle" = lower(var.node_capacity_type)
        # The Karpenter chart pins its controller to nodes with this label, so
        # it runs on this fixed group and never on nodes it launched itself.
        # Without it, the controller is unschedulable and nothing scales.
        "karpenter.sh/controller" = "true"
      }
    }
  }

  iam_role_permissions_boundary = var.permissions_boundary_arn

  # Karpenter's EC2NodeClass finds the security group for the nodes it launches
  # by this tag, as it finds subnets (tagged in modules/network). Untagged, the
  # node class never becomes Ready and Karpenter silently launches nothing.
  node_security_group_tags = {
    "karpenter.sh/discovery" = "${var.name_prefix}-eks"
  }

  tags = {
    Name = "${var.name_prefix}-eks"
  }
}

# The EBS CSI controller's identity, through EKS Pod Identity rather than IRSA:
# no OIDC trust policy to maintain, and the association is an EKS resource.
data "aws_iam_policy_document" "ebs_csi_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ebs_csi" {
  name                 = "${var.name_prefix}-ebs-csi"
  assume_role_policy   = data.aws_iam_policy_document.ebs_csi_assume.json
  permissions_boundary = var.permissions_boundary_arn
}

resource "aws_iam_role_policy_attachment" "ebs_csi" {
  role       = aws_iam_role.ebs_csi.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
}

# Published for the identity and gitops layers, which are separate roots and
# read these with data sources rather than remote state.
locals {
  published = {
    "/${var.name_prefix}/eks/cluster-name"      = module.eks.cluster_name
    "/${var.name_prefix}/eks/cluster-endpoint"  = module.eks.cluster_endpoint
    "/${var.name_prefix}/eks/cluster-ca"        = module.eks.cluster_certificate_authority_data
    "/${var.name_prefix}/eks/oidc-provider-arn" = module.eks.oidc_provider_arn
    "/${var.name_prefix}/eks/oidc-issuer-url"   = module.eks.cluster_oidc_issuer_url
    "/${var.name_prefix}/eks/cluster-sg-id"     = module.eks.cluster_security_group_id
    "/${var.name_prefix}/eks/node-sg-id"        = module.eks.node_security_group_id
  }
}

resource "aws_ssm_parameter" "published" {
  for_each = local.published

  name        = each.key
  type        = "SecureString"
  value       = each.value
  key_id      = var.kms_key_arn
  description = "Published by the platform layer for ${var.name_prefix}."
}
