output "oci_vcn_cidr" {
  description = "VCN CIDR to provide to the GCP organization for its firewall rule"
  value       = var.oci_vcn_cidr
}

output "oci_vcn_id" {
  description = "VCN used by FastConnect and the Omni edge location"
  value       = oci_core_vcn.vcn.id
}

output "oci_subnet_id" {
  description = "Private subnet used by the Omni edge location"
  value       = oci_core_subnet.private.id
}

output "virtual_circuit_id" {
  description = "FastConnect virtual circuit OCID"
  value       = oci_core_virtual_circuit.vc.id
}

output "drg_id" {
  description = "Dynamic Routing Gateway OCID"
  value       = oci_core_drg.drg.id
}

output "edge_location_id" {
  description = "CAST AI OCI edge location ID"
  value       = castai_edge_location.oci.id
}

output "edge_location_name" {
  description = "CAST AI OCI edge location name"
  value       = castai_edge_location.oci.name
}
