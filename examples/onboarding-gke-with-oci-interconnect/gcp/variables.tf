variable "gcp_project" {
  description = "GCP project containing the existing GKE cluster and network"
  type        = string
}

variable "gcp_region" {
  description = "GCP region for the Cloud Router and Partner Interconnect attachment"
  type        = string
}

variable "gcp_vpc_name" {
  description = "Name of the existing VPC used by the GKE cluster"
  type        = string
}

variable "gcp_subnet_name" {
  description = "Name of the existing GKE subnetwork in gcp_region"
  type        = string
}

variable "gke_cluster_name" {
  description = "Existing GKE cluster name; used to read pod and service CIDRs"
  type        = string
}

variable "gke_cluster_location" {
  description = "GKE cluster region or zone"
  type        = string
}

variable "castai_api_url" {
  description = "CAST AI API URL"
  type        = string
  default     = "https://api.cast.ai"
}

variable "kvisor_grpc_url" {
  description = "CAST AI Kvisor gRPC URL"
  type        = string
  default     = "kvisor.prod-master.cast.ai:443"
}

variable "castai_api_token" {
  description = "CAST AI API token; supply through TF_VAR_castai_api_token"
  type        = string
  sensitive   = true
}

variable "organization_id" {
  description = "CAST AI organization ID"
  type        = string
}

variable "cluster_id" {
  description = "CAST AI ID of the existing GKE cluster; initial CAST AI onboarding is a prerequisite"
  type        = string
}

variable "gcp_router_name" {
  description = "Name of the Cloud Router to create"
  type        = string
  default     = "castai-omni-gcp-oci-router"
}

variable "gcp_router_asn" {
  description = "Cloud Router ASN; Partner Interconnect requires 16550"
  type        = number
  default     = 16550

  validation {
    condition     = var.gcp_router_asn == 16550
    error_message = "GCP Partner Interconnect requires the Cloud Router local ASN to be 16550."
  }
}

variable "gcp_attachment_name" {
  description = "Name of the Partner Interconnect VLAN attachment"
  type        = string
  default     = "castai-omni-gcp-oci-attachment"
}

variable "gcp_edge_availability_domain" {
  description = "Edge availability domain for the VLAN attachment; use a second attachment for production HA"
  type        = string
  default     = "AVAILABILITY_DOMAIN_1"

  validation {
    condition     = contains(["AVAILABILITY_DOMAIN_1", "AVAILABILITY_DOMAIN_2"], var.gcp_edge_availability_domain)
    error_message = "Use the canonical GCP value AVAILABILITY_DOMAIN_1 or AVAILABILITY_DOMAIN_2."
  }
}

variable "gcp_firewall_name" {
  description = "Name of the firewall rule allowing Omni traffic from OCI"
  type        = string
  default     = "castai-omni-allow-oci"
}

variable "gcp_firewall_target_tags" {
  description = "Network tags identifying the GKE nodes or internal load-balancer backends; required to avoid a VPC-wide rule"
  type        = list(string)

  validation {
    condition     = length(var.gcp_firewall_target_tags) > 0
    error_message = "Set at least one explicit GKE network tag; an empty list would make the rule too broad."
  }
}

variable "oci_vcn_cidr" {
  description = "CIDR of the OCI VCN agreed with the OCI organization; used as the firewall source range"
  type        = string
}
