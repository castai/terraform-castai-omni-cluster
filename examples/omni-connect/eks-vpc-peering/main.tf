provider "aws" {
  region = var.region
}

provider "aws" {
  alias  = "edge_us_east_2"
  region = "us-east-2"
}

provider "castai" {
  api_token = var.castai_api_token
  api_url   = var.castai_api_url
}

provider "helm" {
  kubernetes = {
    host                   = module.eks.cluster_endpoint
    cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority_data)

    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.region, "--output", "json"]
    }
  }
}

provider "kubernetes" {
  host                   = module.eks.cluster_endpoint
  cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority_data)

  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.region, "--output", "json"]
  }
}

data "aws_caller_identity" "current" {}

data "aws_region" "edge_us_east_2" {
  provider = aws.edge_us_east_2
}

locals {
  edge_locations = {
    (data.aws_region.edge_us_east_2.region) = module.castai_edge_location_us_east_2
  }
}
# ----------------------------------------------------------
# Edge region in us-east-2
# ----------------------------------------------------------
module "castai_edge_location_us_east_2" {
  source = "../modules/edge-region-aws"

  providers = {
    aws.main = aws
    aws.edge = aws.edge_us_east_2
  }

  name            = "${var.cluster_name}-east2"
  description     = "US AWS edge location with EKS VPC peering"
  cluster_id      = castai_omni_cluster.this.id
  organization_id = castai_omni_cluster.this.organization_id
  vpc_cidr        = "10.60.0.0/16"
  zones           = ["us-east-2a"]

  main_vpc_id                    = module.vpc.vpc_id
  main_vpc_cidr                  = local.vpc_cidr
  main_route_table_ids           = module.vpc.private_route_table_ids
  main_cluster_security_group_id = module.eks.cluster_primary_security_group_id
  main_node_security_group_id    = module.eks.node_security_group_id

  edge_configurations = {
    default = {
      name               = "main"
      boot_disk_size_gib = 150
      tags = {
        ManagedBy = "terraform"
      }
    }
  }
  default_edge_configuration_name = "default"

  tags = {
    ManagedBy = "terraform"
  }

  depends_on = [castai_omni_cluster.this]
}
