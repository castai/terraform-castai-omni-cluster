output "gcp_pairing_key" {
  description = "Pairing key to provide to the OCI organization for its FastConnect virtual circuit"
  value       = google_compute_interconnect_attachment.attachment.pairing_key
  sensitive   = true
}

output "gcp_subnet_cidr" {
  description = "CIDR of the existing GKE subnetwork; provide it to the OCI organization"
  value       = data.google_compute_subnetwork.subnet.ip_cidr_range
}

output "gke_pod_cidrs" {
  description = "Pod CIDRs used by the GKE cluster; provide them to the OCI organization for routing"
  value       = local.gke_pod_cidrs
}

output "gke_service_cidr" {
  description = "Service CIDR used by the GKE cluster; provide it to the OCI organization for routing"
  value       = data.google_container_cluster.gke.services_ipv4_cidr
}

output "gcp_router_name" {
  description = "Cloud Router name for BGP status checks"
  value       = google_compute_router.router.name
}

output "gcp_region" {
  description = "Region of the Cloud Router and VLAN attachment"
  value       = var.gcp_region
}

output "gcp_project" {
  description = "Project of the Cloud Router and VLAN attachment"
  value       = var.gcp_project
}

output "castai_cluster_id" {
  description = "CAST AI cluster ID on which Omni was enabled"
  value       = module.castai_omni_cluster.cluster_id
}

output "castai_organization_id" {
  description = "CAST AI organization ID of the Omni-enabled cluster"
  value       = module.castai_omni_cluster.organization_id
}
