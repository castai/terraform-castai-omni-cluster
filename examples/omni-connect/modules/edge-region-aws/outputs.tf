output "edge_location_id" {
  description = "ID of the native edge location"
  value       = module.edge_location.edge_location_id
}

output "edge_location_name" {
  description = "Name of the native edge location"
  value       = module.edge_location.edge_location_name
}

output "edge_configuration_ids" {
  description = "Edge configuration IDs by configuration key"
  value       = module.edge_location.edge_configuration_ids
}

output "vpc_id" {
  description = "ID of the peered edge VPC, or null when peering is disabled"
  value       = try(aws_vpc.peered[0].id, null)
}

output "subnet_ids" {
  description = "IDs of the peered edge private subnets"
  value       = aws_subnet.peered[*].id
}

output "vpc_peering_connection_id" {
  description = "ID of the peering connection, or null when peering is disabled"
  value       = try(aws_vpc_peering_connection.edge[0].id, null)
}
