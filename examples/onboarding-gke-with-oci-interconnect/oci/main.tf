# ==============================================================================
# OCI SIDE - INTERCONNECT (DRG + FastConnect virtual circuit)
# The network (VCN, subnet, routing, security) lives in network.tf.
# The test VM is created by ../scripts/setup-oci.sh.
# ==============================================================================

# DRG (Dynamic Routing Gateway)
resource "oci_core_drg" "drg" {
  compartment_id = var.oci_compartment_id
  display_name   = var.oci_drg_name
}

# Attach DRG to the VCN
resource "oci_core_drg_attachment" "vcn" {
  drg_id       = oci_core_drg.drg.id
  vcn_id       = oci_core_vcn.vcn.id
  display_name = var.oci_drg_attachment_name
}

# ==============================================================================
# INTERCONNECT HANDSHAKE (FastConnect virtual circuit)
# Requires the pairing key from the GCP org (var.gcp_pairing_key).
# ==============================================================================

# Find the Google Cloud FastConnect provider service in the region
data "oci_core_fast_connect_provider_services" "all" {
  compartment_id = var.oci_compartment_id
}

locals {
  google_provider_service_id = one([
    for s in data.oci_core_fast_connect_provider_services.all.fast_connect_provider_services :
    s.id if s.provider_name == "Google Cloud"
  ])
}

# Virtual Circuit using the GCP pairing key.
# type PRIVATE = the circuit rides the provider's infrastructure (Google Cloud
# Partner Interconnect), terminated on the DRG. customer_bgp_asn is NOT set:
# for provider circuits the peer ASN is taken from the pairing key.
# The GCP attachment is pre-activated, so BGP comes up automatically once
# this circuit is provisioned.
resource "oci_core_virtual_circuit" "vc" {
  compartment_id            = var.oci_compartment_id
  type                      = "PRIVATE"
  provider_service_id       = local.google_provider_service_id
  provider_service_key_name = var.gcp_pairing_key
  gateway_id                = oci_core_drg.drg.id
  bandwidth_shape_name      = var.oci_vc_bandwidth
  display_name              = var.oci_vc_name
  ip_mtu                    = "MTU_9000" # align with the GCP VPC's jumbo frames
}
