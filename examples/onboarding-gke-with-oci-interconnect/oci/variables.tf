# ==============================================================================
# OCI SIDE - VARIABLES
# Creates the full network (VCN, subnet, routing, security) plus the
# interconnect (DRG, virtual circuit). The test VM is created separately
# by ../scripts/setup-oci.sh.
# Applied by the OCI organization with its own credentials.
# ==============================================================================

variable "oci_compartment_id" {
  description = "OCI compartment OCID"
  type        = string
  # No default on purpose: set it explicitly in terraform.tfvars.
}

variable "oci_region" {
  description = "OCI region"
  type        = string
  # No default on purpose: set it explicitly in terraform.tfvars.
}

# ------------------------------------------------------------------------------
# Network (created by this stack)
# ------------------------------------------------------------------------------
variable "oci_vcn_name" {
  type    = string
  default = "omnipoc-oci-gcp-vcn"
}

variable "oci_vcn_cidr" {
  description = "VCN CIDR - share this with the GCP org"
  type        = string
  default     = "10.0.2.0/24"
}

variable "oci_subnet_name" {
  type    = string
  default = "omnipoc-oci-gcp-subnet"
}

variable "oci_subnet_cidr" {
  description = "CIDR of the PRIVATE subnet (no public IPs; e.g. for CAST AI Omni edge locations). Must be inside the VCN CIDR."
  type        = string
  default     = "10.0.2.0/25"
}

variable "oci_public_subnet_name" {
  type    = string
  default = "omnipoc-oci-gcp-public-subnet"
}

variable "oci_public_subnet_cidr" {
  description = "CIDR of the public subnet hosting the test VM (must be inside the VCN CIDR, not overlapping the private subnet)"
  type        = string
  default     = "10.0.2.128/25"
}

variable "oci_vm_public_ip" {
  description = "true = the test VM gets a public IP: adds the IGW, the 0.0.0.0/0 route, and the SSH-from-anywhere ingress rule"
  type        = bool
  default     = true
}

# ------------------------------------------------------------------------------
# Interconnect resources (created by this stack)
# ------------------------------------------------------------------------------
variable "oci_drg_name" {
  type    = string
  default = "omnipoc-oci-gcp-drg"
}

variable "oci_drg_attachment_name" {
  type    = string
  default = "omnipoc-gcp-drg-attachment"
}

variable "oci_vc_name" {
  type    = string
  default = "omnipoc-oci-gcp-virtual-circuit"
}

variable "oci_vc_bandwidth" {
  description = "FastConnect bandwidth for the virtual circuit (1, 2, 5, 10, 20, 50 Gbps for Google Cloud)"
  type        = string
  default     = "1 Gbps"
}

# ------------------------------------------------------------------------------
# Values that must be coordinated with the GCP organization
# ------------------------------------------------------------------------------
variable "gcp_pairing_key" {
  description = "Pairing key from the GCP Partner Interconnect attachment - the GCP org must give you this (output of their stack)"
  type        = string
  # No default: the apply fails fast with a clear error if it is not provided.
}

variable "gcp_subnet_cidr" {
  description = "GCP subnet CIDR - the GCP org must tell you this (used for the route table and security list)"
  type        = string
  # No default on purpose: always confirm the real CIDR with the GCP org.
}
