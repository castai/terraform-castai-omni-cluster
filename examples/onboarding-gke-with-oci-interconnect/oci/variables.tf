variable "oci_tenancy_id" {
  description = "OCI tenancy OCID; must match the configured OCI providers"
  type        = string
}

variable "oci_compartment_id" {
  description = "OCI compartment OCID for network and edge-location resources"
  type        = string
}

variable "oci_region" {
  description = "OCI region for FastConnect and the edge location"
  type        = string
}

variable "oci_home_region" {
  description = "OCI tenancy home region for IAM resources"
  type        = string
}

variable "oci_vcn_name" {
  description = "Name of the VCN to create"
  type        = string
  default     = "castai-omni-oci-gcp-vcn"
}

variable "oci_vcn_cidr" {
  description = "VCN CIDR; must not overlap any GKE node, pod, or service CIDR"
  type        = string

  validation {
    condition     = can(cidrnetmask(var.oci_vcn_cidr))
    error_message = "oci_vcn_cidr must be a valid IPv4 CIDR."
  }
}

variable "oci_subnet_name" {
  description = "Name of the private Omni subnet"
  type        = string
  default     = "castai-omni-oci-gcp-private"
}

variable "oci_subnet_cidr" {
  description = "Private subnet CIDR contained within oci_vcn_cidr"
  type        = string

  validation {
    condition = can(cidrnetmask(var.oci_subnet_cidr)) && can(cidrnetmask(var.oci_vcn_cidr)) && (
      contains(
        cidrsubnets(
          var.oci_vcn_cidr,
          tonumber(split("/", var.oci_subnet_cidr)[1]) - tonumber(split("/", var.oci_vcn_cidr)[1])
        ),
        var.oci_subnet_cidr
      ) || var.oci_subnet_cidr == var.oci_vcn_cidr
    )
    error_message = "oci_subnet_cidr must be a valid subnet contained within oci_vcn_cidr."
  }
}

variable "oci_drg_name" {
  description = "Name of the Dynamic Routing Gateway"
  type        = string
  default     = "castai-omni-oci-gcp-drg"
}

variable "oci_drg_attachment_name" {
  description = "Name of the DRG attachment"
  type        = string
  default     = "castai-omni-oci-gcp-drg-attachment"
}

variable "oci_vc_name" {
  description = "Name of the FastConnect virtual circuit"
  type        = string
  default     = "castai-omni-oci-gcp-virtual-circuit"
}

variable "oci_vc_bandwidth" {
  description = "FastConnect bandwidth supported by the Google Cloud provider service"
  type        = string
  default     = "1 Gbps"
}

variable "oci_vc_mtu" {
  description = "Virtual-circuit MTU; must match the end-to-end GCP/OCI path"
  type        = string
  default     = "MTU_1500"

  validation {
    condition     = contains(["MTU_1500", "MTU_9000"], var.oci_vc_mtu)
    error_message = "Use MTU_1500 or MTU_9000 and verify the complete network path."
  }
}

variable "gcp_pairing_key" {
  description = "Pairing key from the GCP Partner Interconnect attachment"
  type        = string
  sensitive   = true
}

variable "gcp_subnet_cidr" {
  description = "GKE node subnetwork CIDR from the GCP stack output"
  type        = string
}

variable "gke_pod_cidrs" {
  description = "GKE pod CIDRs from the GCP stack output; routed through the DRG"
  type        = list(string)
}

variable "gke_service_cidr" {
  description = "GKE service CIDR from the GCP stack output; routed through the DRG"
  type        = string
}

variable "castai_api_url" {
  description = "CAST AI API URL"
  type        = string
  default     = "https://api.cast.ai"
}

variable "castai_api_token" {
  description = "CAST AI API token; supply through a protected environment or secret manager"
  type        = string
  sensitive   = true
}

variable "organization_id" {
  description = "CAST AI organization ID"
  type        = string
}

variable "cluster_id" {
  description = "CAST AI ID of the existing GKE cluster with Omni enabled"
  type        = string
}

variable "edge_location_name" {
  description = "Unique name for the OCI edge location"
  type        = string
}

variable "edge_location_addons" {
  description = "Optional Omni edge addons; defaults to the provider's standard addon selection"
  type = list(object({
    name   = string
    values = optional(string)
  }))
  default = null
}

variable "tags" {
  description = "Freeform tags for OCI resources"
  type        = map(string)
  default = {
    ManagedBy = "terraform"
  }
}
