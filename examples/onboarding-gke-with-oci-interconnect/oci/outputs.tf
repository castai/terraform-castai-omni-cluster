# ==============================================================================
# OCI SIDE - OUTPUTS
# ==============================================================================

output "oci_vcn_cidr" {
  description = "SHARE THIS with the GCP organization - they need it for their firewall rule"
  value       = var.oci_vcn_cidr
}

output "oci_vcn_id" {
  value = oci_core_vcn.vcn.id
}

output "oci_subnet_id" {
  description = "PRIVATE subnet OCID (no public IPs; e.g. for CAST AI Omni edge locations)"
  value       = oci_core_subnet.subnet.id
}

output "oci_public_subnet_id" {
  description = "PUBLIC subnet OCID - pass this to scripts/setup-oci.sh (OCI_SUBNET_ID) to deploy the test VM"
  value       = oci_core_subnet.public.id
}

output "virtual_circuit_id" {
  value = oci_core_virtual_circuit.vc.id
}

output "drg_id" {
  value = oci_core_drg.drg.id
}

# Final banner. Printed at the end of `terraform apply`, or any time with:
# terraform output -raw setup_complete
output "setup_complete" {
  description = "Final summary banner (handoff values, BGP check)"
  value       = <<-EOT
    =======================================================
    OCI SIDE COMPLETE!

    Virtual circuit provisioned with the GCP pairing key.
    BGP typically establishes within a few minutes (the GCP
    attachment is pre-activated on the other side).

    SHARE WITH THE GCP ORGANIZATION:
      VCN CIDR:  ${var.oci_vcn_cidr}

    The GCP org can check BGP status with:
      gcloud compute routers get-status <router-name> --region=<gcp-region> --project=<gcp-project>

    NEXT STEP - deploy the test VM (into the PUBLIC subnet):
      cd ../scripts
      OCI_SUBNET_ID=${oci_core_subnet.public.id} ./setup-oci.sh

    Once BGP is ESTABLISHED, test connectivity from any instance
    in the VCN (get the GCP VM's private IP from the GCP org):
      ping -c 4 <gcp-vm-private-ip>
    =======================================================
  EOT
}
