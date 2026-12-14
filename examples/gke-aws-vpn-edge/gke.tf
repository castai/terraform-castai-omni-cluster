resource "google_container_cluster" "gke" {
  name     = var.gke_cluster_name
  location = var.gcp_zone

  network    = google_compute_network.vpc.id
  subnetwork = google_compute_subnetwork.nodes.id

  ip_allocation_policy {
    cluster_secondary_range_name  = "pods"
    services_secondary_range_name = "services"
  }

  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = false
    master_ipv4_cidr_block  = var.gcp_master_cidr
  }

  # Small default pool for the Omni main cluster PoC.
  initial_node_count = var.gke_node_count

  node_config {
    machine_type = var.gke_node_machine_type

    oauth_scopes = [
      "https://www.googleapis.com/auth/cloud-platform",
    ]

    tags = ["${var.name_prefix}-gke-node"]
  }

  release_channel {
    channel = "REGULAR"
  }

  deletion_protection = false

  depends_on = [
    google_compute_router_nat.nat,
    google_project_service.required,
  ]
}

locals {
  gke_pod_cidrs = distinct(concat(
    [google_container_cluster.gke.cluster_ipv4_cidr],
    [var.gcp_pods_cidr],
  ))
}
