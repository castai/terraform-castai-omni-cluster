resource "google_compute_network" "vpc" {
  name                    = "${var.name_prefix}-vpc"
  auto_create_subnetworks = false
  routing_mode            = "REGIONAL"

  depends_on = [google_project_service.required]
}

resource "google_compute_subnetwork" "nodes" {
  name          = "${var.name_prefix}-nodes"
  network       = google_compute_network.vpc.id
  region        = var.gcp_region
  ip_cidr_range = var.gcp_vpc_cidr

  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = var.gcp_pods_cidr
  }

  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = var.gcp_services_cidr
  }

  private_ip_google_access = true
}

resource "google_compute_router" "router" {
  name    = "${var.name_prefix}-router"
  network = google_compute_network.vpc.id
  region  = var.gcp_region

  bgp {
    asn = var.gcp_router_asn
  }
}

resource "google_compute_router_nat" "nat" {
  name                               = "${var.name_prefix}-nat"
  router                             = google_compute_router.router.name
  region                             = var.gcp_region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"
}

resource "google_compute_firewall" "allow_internal" {
  name    = "${var.name_prefix}-allow-internal"
  network = google_compute_network.vpc.id

  allow {
    protocol = "all"
  }

  source_ranges = [
    var.gcp_vpc_cidr,
    var.gcp_pods_cidr,
    var.gcp_services_cidr,
  ]
}

# Intentionally broad for this PoC: edge pods talk to main-cluster pods
# directly over the VPN (PRIVATE-PATH-PROOF.md section 6.3), which uses
# arbitrary pod ports. A hardened variant narrows this to the Omni LB ports
# only — UDP 51840 (WireGuard) and TCP 8443/8132 (k0s API/konnectivity) —
# see the README "Security notes" section.
resource "google_compute_firewall" "allow_aws_ingress" {
  name    = "${var.name_prefix}-allow-aws-ingress"
  network = google_compute_network.vpc.id

  allow {
    protocol = "all"
  }

  source_ranges = [var.aws_vpc_cidr]
}

resource "google_compute_firewall" "allow_ssh_iap" {
  name    = "${var.name_prefix}-allow-ssh-iap"
  network = google_compute_network.vpc.id

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["${var.name_prefix}-gke-node"]
}
