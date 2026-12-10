output "edge_location_id" {
  description = "ID of the native edge location"
  value       = castai_edge_location.this.id
}

output "edge_location_name" {
  description = "Name of the native edge location"
  value       = castai_edge_location.this.name
}

output "edge_configuration_ids" {
  description = "Edge configuration IDs by configuration key"
  value = {
    for key, configuration in castai_edge_configuration.this : key => configuration.id
  }
}

output "vpc_id" {
  description = "ID of the edge VPC"
  value       = aws_vpc.peered.id
}

output "subnet_ids" {
  description = "IDs of the edge private subnets"
  value       = aws_subnet.peered[*].id
}

output "vpc_peering_connection_id" {
  description = "ID of the peering connection, or null when peering is disabled"
  value       = try(aws_vpc_peering_connection.edge[0].id, null)
}
