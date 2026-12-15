# OCI side: FastConnect and the Omni edge location share one VCN/subnet.
# No public subnet, test VM, or SSH access is created.

resource "oci_core_drg" "drg" {
  compartment_id = var.oci_compartment_id
  display_name   = var.oci_drg_name
}

resource "oci_core_drg_attachment" "vcn" {
  drg_id       = oci_core_drg.drg.id
  vcn_id       = oci_core_vcn.vcn.id
  display_name = var.oci_drg_attachment_name
}

data "oci_core_fast_connect_provider_services" "all" {
  compartment_id = var.oci_compartment_id
}

locals {
  google_provider_service_id = one([
    for service in data.oci_core_fast_connect_provider_services.all.fast_connect_provider_services :
    service.id if service.provider_name == "Google Cloud"
  ])
}

resource "oci_core_virtual_circuit" "vc" {
  compartment_id            = var.oci_compartment_id
  type                      = "PRIVATE"
  provider_service_id       = local.google_provider_service_id
  provider_service_key_name = var.gcp_pairing_key
  gateway_id                = oci_core_drg.drg.id
  bandwidth_shape_name      = var.oci_vc_bandwidth
  display_name              = var.oci_vc_name
  ip_mtu                    = var.oci_vc_mtu
}

# The OCI edge-location module v2.6.0 always creates a new VCN and does not
# expose vcn_peered. This example therefore uses the provider resource directly
# so the edge location references the FastConnect VCN and private subnet.
data "oci_identity_availability_domains" "ads" {
  compartment_id = var.oci_compartment_id
}

resource "oci_identity_user" "castai" {
  provider       = oci.home
  compartment_id = var.oci_tenancy_id
  name           = "castai-omni-${var.edge_location_name}"
  description    = "CAST AI user for Omni edge location ${var.edge_location_name}"
  email          = "castai-omni-${var.edge_location_name}@cast.ai"
  freeform_tags  = local.common_tags
}

resource "oci_identity_group" "castai" {
  provider       = oci.home
  compartment_id = var.oci_tenancy_id
  name           = "castai-omni-${var.edge_location_name}"
  description    = "CAST AI group for Omni edge location ${var.edge_location_name}"
  freeform_tags  = local.common_tags
}

resource "oci_identity_user_group_membership" "castai" {
  provider = oci.home
  user_id  = oci_identity_user.castai.id
  group_id = oci_identity_group.castai.id
}

resource "oci_identity_policy" "castai" {
  provider       = oci.home
  compartment_id = var.oci_compartment_id
  name           = "castai-omni-${var.edge_location_name}"
  description    = "CAST AI permissions for Omni edge location ${var.edge_location_name}"
  version_date   = "2025-10-20"

  statements = [
    "Allow group id ${oci_identity_group.castai.id} to manage instance-family in compartment id ${var.oci_compartment_id}",
    "Allow group id ${oci_identity_group.castai.id} to manage volume-family in compartment id ${var.oci_compartment_id}",
    "Allow group id ${oci_identity_group.castai.id} to use virtual-network-family in compartment id ${var.oci_compartment_id}",
    "Allow group id ${oci_identity_group.castai.id} to read virtual-network-family in compartment id ${var.oci_compartment_id}",
  ]

  freeform_tags = local.common_tags
}

resource "tls_private_key" "castai_api_key" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "oci_identity_api_key" "castai" {
  provider  = oci.home
  user_id   = oci_identity_user.castai.id
  key_value = tls_private_key.castai_api_key.public_key_pem

  depends_on = [
    oci_identity_user_group_membership.castai,
    oci_identity_policy.castai,
  ]
}

resource "castai_edge_location" "oci" {
  name               = var.edge_location_name
  description        = "OCI edge location connected privately to GKE through FastConnect"
  region             = var.oci_region
  cluster_id         = var.cluster_id
  organization_id    = var.organization_id
  control_plane_mode = "SHARED"
  addons             = var.edge_location_addons

  zones = [
    for ad in data.oci_identity_availability_domains.ads.availability_domains : {
      id   = regex("-(\\d+)$", ad.name)[0]
      name = ad.name
    }
  ]

  oci = {
    tenancy_id            = var.oci_tenancy_id
    compartment_id        = var.oci_compartment_id
    user_id_wo            = oci_identity_user.castai.id
    fingerprint_wo        = oci_identity_api_key.castai.fingerprint
    private_key_base64_wo = base64encode(tls_private_key.castai_api_key.private_key_pem)
    vcn_id                = oci_core_vcn.vcn.id
    vcn_cidr              = var.oci_vcn_cidr
    vcn_peered            = true
    subnet_id             = oci_core_subnet.private.id
    security_group_id     = oci_core_network_security_group.omni.id
  }

  depends_on = [oci_core_virtual_circuit.vc]
}
