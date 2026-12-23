output "gke_cluster_name" {
  description = "GKE cluster name"
  value       = google_container_cluster.gke.name
}

output "gke_cluster_endpoint" {
  description = "GKE control-plane endpoint"
  value       = google_container_cluster.gke.endpoint
}

output "gcp_vpc_name" {
  description = "GCP VPC name"
  value       = google_compute_network.vpc.name
}

output "aws_vpc_id" {
  description = "AWS edge VPC ID"
  value       = aws_vpc.edge.id
}

output "aws_private_subnet_ids" {
  description = "AWS private subnet IDs used by the Omni edge location"
  value       = aws_subnet.private[*].id
}

output "castai_cluster_id" {
  description = "CAST AI cluster ID"
  value       = module.castai_omni_cluster.cluster_id
}

output "castai_organization_id" {
  description = "CAST AI organization ID"
  value       = module.castai_omni_cluster.organization_id
}

output "edge_location_id" {
  description = "CAST AI AWS edge location ID"
  value       = module.castai_aws_edge_location.edge_location_id
}

output "edge_location_name" {
  description = "CAST AI AWS edge location name"
  value       = module.castai_aws_edge_location.edge_location_name
}

output "vpn_tunnel_status_hint" {
  description = "How to check VPN tunnel status after apply"
  value       = "gcloud compute vpn-tunnels list --region=${var.gcp_region} && aws ec2 describe-vpn-connections --region ${var.aws_region} --query 'VpnConnections[].VgwTelemetry'"
}
