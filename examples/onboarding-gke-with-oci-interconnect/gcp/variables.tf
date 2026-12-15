# ==============================================================================
# GCP SIDE (INTERCONNECT-ONLY) - VARIABLES
# Connects an EXISTING VPC to OCI. No VPC, subnet, or VM is created here.
# Applied by the GCP organization with its own credentials.
# ==============================================================================

variable "gcp_project" {
  description = "GCP project ID"
  type        = string
  # No default on purpose: set it explicitly in terraform.tfvars.
}

variable "gcp_region" {
  description = "GCP region (must support Partner Interconnect)"
  type        = string
  # No default on purpose: set it explicitly in terraform.tfvars.
}

# ------------------------------------------------------------------------------
# Existing network
# ------------------------------------------------------------------------------
variable "gcp_vpc_name" {
  description = "Name of the EXISTING VPC to connect (not created by this stack)"
  type        = string
}

variable "gcp_subnet_name" {
  description = "Name of the EXISTING subnet in the VPC - its CIDR is read automatically and shared with the OCI org"
  type        = string
}

# ------------------------------------------------------------------------------
# Interconnect resources (created by this stack)
# ------------------------------------------------------------------------------
variable "gcp_router_name" {
  type    = string
  default = "omnipoc-gcp-oci-router"
}

variable "gcp_router_asn" {
  description = "BGP ASN for the GCP Cloud Router (private ASN; no need to share it - the pairing key encodes the peering)"
  type        = number
  default     = 16550
}

variable "gcp_attachment_name" {
  type    = string
  default = "omnipoc-gcp-oci-attachment"
}

# ------------------------------------------------------------------------------
# Values that must be coordinated with the OCI organization
# ------------------------------------------------------------------------------
variable "oci_vcn_cidr" {
  description = "OCI VCN CIDR - the OCI org must tell you this (used for the firewall rule)"
  type        = string
}
