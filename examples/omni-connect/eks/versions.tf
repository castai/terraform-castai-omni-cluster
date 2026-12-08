terraform {
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.23.0, < 7.0.0"
    }
    castai = {
      source  = "castai/castai"
      version = "~> 9.27.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = ">= 3.1.0, < 4.0.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.2"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.12"
    }
  }
}

provider "aws" {
  region = var.region
}

# The edge VM lives in another region: same account, no extra setup.
provider "aws" {
  alias  = "edge"
  region = var.edge_region
}

# Second native edge (Europe) for MIG GPU autoscaling — no manual VM required.
provider "aws" {
  alias  = "edge_eu"
  region = var.edge_mig_region
}

provider "castai" {
  api_token = var.castai_api_token
  api_url   = var.castai_api_url
}

provider "helm" {
  kubernetes = {
    host                   = aws_eks_cluster.omni.endpoint
    cluster_ca_certificate = base64decode(aws_eks_cluster.omni.certificate_authority[0].data)

    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      # --output json: the CLI's table formatter breaks exec plugins.
      args = ["eks", "get-token", "--cluster-name", aws_eks_cluster.omni.name, "--region", var.region, "--output", "json"]
    }
  }
}

variable "region" {
  description = "Region for the EKS cluster"
  type        = string
  default     = "us-east-1"
}

variable "edge_region" {
  description = "Region for the US native edge location (and manual edge VM)"
  type        = string
  default     = "us-east-2"
}

variable "edge_mig_region" {
  description = "Europe region for a second native edge location used for RTX MIG GPU DRA (g7/g7e)"
  type        = string
  default     = "eu-central-1"
}

variable "cluster_name" {
  type    = string
  default = "omni-connect"
}

variable "cluster_nodes" {
  type    = number
  default = 2
}

variable "node_instance_type" {
  type    = string
  default = "t3.large"
}

variable "edge_instance_type" {
  type    = string
  default = "t3.large"
}

variable "chart_version" {
  description = "omni-connect Helm chart version"
  type        = string
  default     = "0.0.0-ci.412cc831"
}

variable "image_tag" {
  description = "omni-cluster-agent / omni-node-agent image tag (defaults to chart_version)"
  type        = string
  default     = "0.0.0-ci.412cc831"
}

variable "registry" {
  description = "OCI registry path for the omni-connect chart (without oci://)"
  type        = string
  default     = "us-central1-docker.pkg.dev/cicd-master-oxk5/helm-charts-public"
}

variable "image_registry" {
  description = "Container registry for omni-cluster-agent / omni-node-agent (defaults to registry)"
  type        = string
  default     = "ghcr.io/castai/images"
}

variable "castai_api_token" {
  description = "CAST AI API token used to onboard the cluster and configure autoscaling"
  type        = string
  sensitive   = true
}

variable "castai_api_url" {
  description = "CAST AI API URL"
  type        = string
  default     = "https://api.cast.ai"
}

data "aws_caller_identity" "current" {}

output "edge_ips" {
  description = "Public IPs of the edge VMs by name"
  value       = { for edge in local.edges : edge.name => edge.public_ip }
}

output "kubeconfig_command" {
  description = "Fetch the cluster kubeconfig with this command"
  value       = "aws eks update-kubeconfig --name ${aws_eks_cluster.omni.name} --region ${var.region}"
}

output "ssh_commands" {
  description = "Reach each edge VM over ssh from this module directory"
  value       = { for edge in local.edges : edge.name => "ssh -i .edge_ssh_key -o IdentitiesOnly=yes ${edge.ssh_user}@${edge.public_ip}" }
}

output "greetings_bucket" {
  value = aws_s3_bucket.greetings.id
}

output "castai_cluster_id" {
  description = "CAST AI cluster ID created during EKS onboarding"
  value       = module.castai_eks_cluster.cluster_id
}

output "edge_location_id" {
  description = "Native CAST AI edge location in the edge region"
  value       = module.castai_edge_location.edge_location_id
}

output "edge_node_template_name" {
  description = "Node template used to autoscale native omni-connect edges"
  value       = castai_node_template.omni_edge.name
}

output "edge_location_name" {
  description = "Edge location name used by the omni.cast.ai/edge-location-name node selector"
  value       = module.castai_edge_location.edge_location_name
}

output "edge_mig_location_id" {
  description = "Native CAST AI Europe edge location for MIG GPU DRA"
  value       = module.castai_edge_location_eu.edge_location_id
}

output "edge_mig_location_name" {
  description = "Europe MIG edge location name (omni.cast.ai/edge-location-name)"
  value       = module.castai_edge_location_eu.edge_location_name
}

output "edge_mig_node_template_name" {
  description = "Node template for MIG GPU DRA on the Europe edge (dra-eu-edge-mig)"
  value       = castai_node_template.dra_eu_edge_mig.name
}

output "dra_main_region_node_template_name" {
  description = "Node template for DRA GPUs in the main EKS region (dra-main-region)"
  value       = castai_node_template.dra_main_region.name
}

output "dra_us_edge_node_template_name" {
  description = "Node template for DRA GPUs on the US native edge (dra-us-edge)"
  value       = castai_node_template.dra_us_edge.name
}

output "spot_only_main_and_edge_node_template_name" {
  description = "Spot-only DRA template spanning main region + US/EU edges (spot-only-main-and-edge)"
  value       = castai_node_template.spot_only_main_and_edge.name
}
