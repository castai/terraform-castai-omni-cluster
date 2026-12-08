resource "tls_private_key" "edge" {
  algorithm = "ED25519"
}

resource "local_file" "edge_ssh_key" {
  content         = tls_private_key.edge.private_key_openssh
  filename        = "${path.module}/.edge_ssh_key"
  file_permission = "0600"
}

module "edge" {
  source = "../modules/edge-aws"

  providers = {
    aws = aws.edge
  }

  name           = "${var.cluster_name}-edge"
  ssh_public_key = tls_private_key.edge.public_key_openssh

  edges = [
    { name = "${var.cluster_name}-edge1", instance_type = var.edge_instance_type },
  ]
}

data "aws_availability_zones" "edge" {
  provider = aws.edge
  state    = "available"
}

data "aws_availability_zones" "edge_eu" {
  provider = aws.edge_eu
  state    = "available"
}

locals {
  edges = module.edge.edges
  edge_location_zones = slice(
    data.aws_availability_zones.edge.names,
    0,
    min(2, length(data.aws_availability_zones.edge.names)),
  )
  edge_mig_location_zones = slice(
    data.aws_availability_zones.edge_eu.names,
    0,
    min(2, length(data.aws_availability_zones.edge_eu.names)),
  )
}
