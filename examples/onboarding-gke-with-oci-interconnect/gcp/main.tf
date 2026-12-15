# ==============================================================================
# GCP SIDE - INTERCONNECT ON AN EXISTING VPC
# Creates: Cloud Router, Partner Interconnect attachment, firewall rule.
# Does NOT create: VPC, subnet, VMs (assumed to exist already).
# ==============================================================================

# The existing VPC to connect
data "google_compute_network" "vpc" {
  name = var.gcp_vpc_name
}

# The existing subnet - its CIDR is shared with the OCI org (route table +
# security list on their side). Read from GCP so it can never drift.
data "google_compute_subnetwork" "subnet" {
  name   = var.gcp_subnet_name
  region = var.gcp_region
}

# Cloud Router
resource "google_compute_router" "router" {
  name    = var.gcp_router_name
  network = data.google_compute_network.vpc.id
  region  = var.gcp_region

  bgp {
    asn = var.gcp_router_asn
  }
}

# Partner Interconnect VLAN Attachment.
# Pre-activated (admin_enabled = true): it stays in PENDING_PARTNER state and
# automatically brings up BGP once the OCI org provisions its virtual circuit
# with the pairing key. Share the pairing key (see outputs) with the OCI org.
#
# NOTE: edge_availability_domain must use the canonical API form
# ("AVAILABILITY_DOMAIN_1"). Any other spelling (e.g. "availability-domain-1")
# makes the provider force a replacement on every plan, which generates a NEW
# pairing key each time.
resource "google_compute_interconnect_attachment" "attachment" {
  name                     = var.gcp_attachment_name
  region                   = var.gcp_region
  router                   = google_compute_router.router.id
  type                     = "PARTNER"
  edge_availability_domain = "AVAILABILITY_DOMAIN_1"
  admin_enabled            = true
}

# Firewall: allow all traffic from the OCI VCN.
# PoC-grade rule: for production, scope it down (specific ports/protocols,
# or target_tags to limit which instances are reachable from OCI).
resource "google_compute_firewall" "allow_oci_ingress" {
  name    = "omnipoc-allow-oci-ingress"
  network = data.google_compute_network.vpc.id

  allow {
    protocol = "all"
  }

  source_ranges = [var.oci_vcn_cidr]
}
