variable "gcp_project_id" {
  description = "GCP project ID for the GKE cluster and VPN"
  type        = string
}

variable "gcp_region" {
  description = "GCP region for the GKE cluster (Frankfurt = europe-west3)"
  type        = string
  default     = "europe-west3"
}

variable "gcp_zone" {
  description = "GCP zone for the zonal GKE cluster"
  type        = string
  default     = "europe-west3-a"
}

variable "aws_region" {
  description = "AWS region for the Omni edge location VPC"
  type        = string
  default     = "eu-central-1"
}

variable "name_prefix" {
  description = "Prefix for resource names"
  type        = string
  default     = "gke-aws-vpn"
}

variable "gcp_vpc_cidr" {
  description = "CIDR for the GCP VPC / GKE node subnet"
  type        = string
  default     = "10.10.0.0/16"
}

variable "gcp_pods_cidr" {
  description = "Secondary CIDR for GKE pods"
  type        = string
  default     = "10.11.0.0/16"
}

variable "gcp_services_cidr" {
  description = "Secondary CIDR for GKE services"
  type        = string
  default     = "10.12.0.0/16"
}

variable "gcp_master_cidr" {
  description = "Private GKE control-plane /28 CIDR (must not overlap other CIDRs)"
  type        = string
  default     = "172.16.0.0/28"
}

variable "aws_vpc_cidr" {
  description = "CIDR for the AWS edge VPC"
  type        = string
  default     = "10.20.0.0/16"
}

variable "gke_cluster_name" {
  description = "Name of the GKE cluster"
  type        = string
  default     = "gke-aws-vpn-omni"
}

variable "gke_node_count" {
  description = "Initial GKE node count"
  type        = number
  default     = 1
}

variable "gke_node_machine_type" {
  description = "GKE node machine type"
  type        = string
  default     = "e2-standard-4"
}

variable "gcp_router_asn" {
  description = "BGP ASN for the GCP Cloud Router (private ASN)"
  type        = number
  default     = 65000
}

variable "aws_bgp_asn" {
  description = "BGP ASN advertised by the AWS VPN gateway"
  type        = number
  default     = 64512
}

variable "castai_api_url" {
  description = "CAST AI API URL"
  type        = string
  default     = "https://api.cast.ai"
}

variable "kvisor_grpc_url" {
  description = "Kvisor gRPC URL"
  type        = string
  default     = "kvisor.prod-master.cast.ai:443"
}

variable "castai_api_token" {
  description = "CAST AI API token"
  type        = string
  sensitive   = true
}

variable "delete_nodes_on_disconnect" {
  description = "Whether CAST AI removes managed nodes when the cluster disconnects"
  type        = bool
  default     = true
}

variable "skip_helm" {
  description = "Skip installing Helm releases; manage them with GitOps instead"
  type        = bool
  default     = false
}

variable "edge_location_name" {
  description = "Name for the AWS Omni edge location (vpc_peered=true, private/internal Omni LBs)"
  type        = string
  default     = "eu-central-1-peered"
}

variable "edge_tunneled_cidrs" {
  description = "Destination CIDRs routed through the main cluster from the edge (empty = direct)"
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Tags applied to AWS resources"
  type        = map(string)
  default = {
    ManagedBy = "terraform"
    Example   = "gke-aws-vpn-edge"
  }
}
