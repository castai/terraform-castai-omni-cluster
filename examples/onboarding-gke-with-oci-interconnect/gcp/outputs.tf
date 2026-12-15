# ==============================================================================
# GCP SIDE - OUTPUTS
# ==============================================================================

output "gcp_pairing_key" {
  description = "SHARE THIS with the OCI organization - they need it as the gcp_pairing_key variable for their stack"
  value       = google_compute_interconnect_attachment.attachment.pairing_key
}

output "gcp_subnet_cidr" {
  description = "SHARE THIS with the OCI organization - they need it for their route table and security list (read from the actual subnet)"
  value       = data.google_compute_subnetwork.subnet.ip_cidr_range
}

# Final banner. Printed at the end of `terraform apply`, or any time with:
# terraform output -raw setup_complete
output "setup_complete" {
  description = "Final summary banner (handoff values, BGP check)"
  value       = <<-EOT
    =======================================================
    GCP SIDE COMPLETE!

    SHARE WITH THE OCI ORGANIZATION:
      Pairing key:  ${google_compute_interconnect_attachment.attachment.pairing_key}
      Subnet CIDR:  ${data.google_compute_subnetwork.subnet.ip_cidr_range}

    The attachment is pre-activated and waits in PENDING_PARTNER
    state. BGP comes up automatically once the OCI org provisions
    its virtual circuit with the pairing key.

    Check BGP status:
      gcloud compute routers get-status ${var.gcp_router_name} --region=${var.gcp_region} --project=${var.gcp_project}

    Once BGP is ESTABLISHED, test connectivity from any VM in
    the VPC (get the OCI VM's private IP from the OCI org):
      ping -c 4 <oci-vm-private-ip>
    =======================================================
  EOT
}
