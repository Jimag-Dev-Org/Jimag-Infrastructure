provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "jimag-autos"
      Environment = var.environment
      Region      = var.aws_region
      ManagedBy   = "terraform"
      Owner       = var.owner
    }
  }
}

provider "helm" {
  kubernetes = {
    host                   = data.aws_ssm_parameter.cluster_endpoint.value
    cluster_ca_certificate = base64decode(data.aws_ssm_parameter.cluster_ca.value)

    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", data.aws_ssm_parameter.cluster_name.value]
    }
  }
}
