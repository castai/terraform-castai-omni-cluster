# GCP side: enable Omni on an existing CAST AI cluster and create the
# Partner Interconnect on its GKE network. The GKE cluster, VPC, subnet,
# and node pools are not created here.

data "google_client_config" "default" {}

data "google_compute_network" "vpc" {
  name = var.gcp_vpc_name
}

data "google_compute_subnetwork" "subnet" {
  name   = var.gcp_subnet_name
  region = var.gcp_region
}

data "google_container_cluster" "gke" {
  project  = var.gcp_project
  name     = var.gke_cluster_name
  location = var.gke_cluster_location
}

locals {
  gke_network_name = element(reverse(split("/", data.google_container_cluster.gke.network)), 0)
  gke_subnet_name  = element(reverse(split("/", data.google_container_cluster.gke.subnetwork)), 0)

  # Include both the cluster pod range and any additional node-pool ranges.
  gke_pod_cidrs = distinct(compact(concat(
    [try(data.google_container_cluster.gke.cluster_ipv4_cidr, "")],
    [
      for nc in flatten(data.google_container_cluster.gke.node_pool[*].network_config) : nc.pod_ipv4_cidr_block
      if nc.pod_ipv4_cidr_block != null && nc.pod_ipv4_cidr_block != ""
    ]
  )))
}

# Enable Omni on a cluster already registered in CAST AI. This installs the
# standard Omni Agent and Liqo; Omni-Connect is explicitly disabled.
module "castai_omni_cluster" {
  source = "../../.."

  k8s_provider    = "gke"
  api_url         = var.castai_api_url
  kvisor_grpc_url = var.kvisor_grpc_url
  api_token       = var.castai_api_token
  organization_id = var.organization_id
  cluster_id      = var.cluster_id
  cluster_name    = var.gke_cluster_name
  namespace       = "castai-omni"

  api_server_address    = "https://${data.google_container_cluster.gke.endpoint}"
  pod_cidrs             = local.gke_pod_cidrs
  service_cidr          = data.google_container_cluster.gke.services_ipv4_cidr
  reserved_subnet_cidrs = [data.google_compute_subnetwork.subnet.ip_cidr_range]

  install_omni_connect = false
}

resource "google_compute_router" "router" {
  name    = var.gcp_router_name
  network = data.google_compute_network.vpc.id
  region  = var.gcp_region

  bgp {
    asn = var.gcp_router_asn
  }

  lifecycle {
    precondition {
      condition     = local.gke_network_name == var.gcp_vpc_name && local.gke_subnet_name == var.gcp_subnet_name
      error_message = "gcp_vpc_name and gcp_subnet_name must identify the network and subnetwork used by the GKE cluster."
    }
  }
}

# The attachment is pre-activated and remains PENDING_PARTNER until OCI
# provisions its virtual circuit with the pairing key.
resource "google_compute_interconnect_attachment" "attachment" {
  name                     = var.gcp_attachment_name
  region                   = var.gcp_region
  router                   = google_compute_router.router.id
  type                     = "PARTNER"
  edge_availability_domain = var.gcp_edge_availability_domain
  admin_enabled            = true
}

# Only the Omni control-plane and Liqo tunnel ports are opened from OCI.
# Target tags must identify the GKE nodes/load-balancer backends explicitly;
# this example never opens these ports to every instance in the VPC.
resource "google_compute_firewall" "allow_oci_omni" {
  name        = var.gcp_firewall_name
  network     = data.google_compute_network.vpc.id
  description = "Omni control-plane and Liqo connectivity from the OCI VCN"
  direction   = "INGRESS"

  source_ranges = [var.oci_vcn_cidr]
  target_tags   = var.gcp_firewall_target_tags

  allow {
    protocol = "tcp"
    ports    = ["8443", "8132"]
  }

  allow {
    protocol = "udp"
    ports    = ["51840"]
  }
}
