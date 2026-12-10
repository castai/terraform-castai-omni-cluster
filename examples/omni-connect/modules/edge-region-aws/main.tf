locals {
  zones = var.zones
  peered_subnet_cidrs = [
    for index in range(length(local.zones)) : cidrsubnet(var.vpc_cidr, 8, index)
  ]
  main_peered_vpc_ingress = {
    api-server = {
      protocol = "tcp"
      port     = 443
    }
    webhooks = {
      protocol = "tcp"
      port     = 8443
    }
    geneve = {
      protocol = "udp"
      port     = 6081
    }
  }
}

data "aws_region" "current" {
  provider = aws.edge
}

resource "aws_vpc" "peered" {
  count    = var.peered ? 1 : 0
  provider = aws.edge

  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = merge(var.tags, {
    Name = "${var.name}-vpc"
  })
}

resource "aws_internet_gateway" "peered" {
  count    = var.peered ? 1 : 0
  provider = aws.edge

  vpc_id = aws_vpc.peered[0].id

  tags = merge(var.tags, {
    Name = "${var.name}-igw"
  })
}

resource "aws_subnet" "peered" {
  count    = var.peered ? length(local.zones) : 0
  provider = aws.edge

  vpc_id            = aws_vpc.peered[0].id
  cidr_block        = local.peered_subnet_cidrs[count.index]
  availability_zone = local.zones[count.index]

  tags = merge(var.tags, {
    Name = "${var.name}-private-${local.zones[count.index]}"
  })
}

resource "aws_nat_gateway" "peered" {
  count    = var.peered ? 1 : 0
  provider = aws.edge

  vpc_id            = aws_vpc.peered[0].id
  availability_mode = "regional"

  tags = merge(var.tags, {
    Name = "${var.name}-nat"
  })

  depends_on = [aws_internet_gateway.peered]
}

resource "aws_route_table" "peered" {
  count    = var.peered ? 1 : 0
  provider = aws.edge

  vpc_id = aws_vpc.peered[0].id

  tags = merge(var.tags, {
    Name = "${var.name}-private"
  })
}

resource "aws_route" "peered_nat" {
  count    = var.peered ? 1 : 0
  provider = aws.edge

  route_table_id         = aws_route_table.peered[0].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.peered[0].id
}

resource "aws_route_table_association" "peered" {
  count    = var.peered ? length(local.zones) : 0
  provider = aws.edge

  subnet_id      = aws_subnet.peered[count.index].id
  route_table_id = aws_route_table.peered[0].id
}

resource "aws_vpc_peering_connection" "edge" {
  count    = var.peered ? 1 : 0
  provider = aws.main

  vpc_id      = var.main_vpc_id
  peer_vpc_id = aws_vpc.peered[0].id
  peer_region = data.aws_region.current.region
  auto_accept = false

  tags = merge(var.tags, {
    Name = "${var.name}-eks-to-edge"
  })
}

resource "aws_vpc_peering_connection_accepter" "edge" {
  count    = var.peered ? 1 : 0
  provider = aws.edge

  vpc_peering_connection_id = aws_vpc_peering_connection.edge[0].id
  auto_accept               = true

  tags = merge(var.tags, {
    Name = "${var.name}-edge-to-eks"
  })
}

resource "aws_route" "main_to_peered" {
  count    = var.peered ? length(var.main_route_table_ids) : 0
  provider = aws.main

  route_table_id            = var.main_route_table_ids[count.index]
  destination_cidr_block    = var.vpc_cidr
  vpc_peering_connection_id = aws_vpc_peering_connection_accepter.edge[0].id
}

resource "aws_route" "peered_to_main" {
  count    = var.peered ? 1 : 0
  provider = aws.edge

  route_table_id            = aws_route_table.peered[0].id
  destination_cidr_block    = var.main_vpc_cidr
  vpc_peering_connection_id = aws_vpc_peering_connection_accepter.edge[0].id
}

resource "aws_security_group_rule" "main_from_peered" {
  for_each = var.peered ? local.main_peered_vpc_ingress : {}
  provider = aws.main

  type              = "ingress"
  security_group_id = each.key == "geneve" ? var.main_node_security_group_id : var.main_cluster_security_group_id
  protocol          = each.value.protocol
  from_port         = each.value.port
  to_port           = each.value.port
  cidr_blocks       = [var.vpc_cidr]
  description       = "Allow ${each.key} traffic from the peered edge VPC ${var.name}"
}

module "edge_location" {
  source  = "castai/omni-edge-location-aws/castai"
  version = "~> 2.6"

  providers = {
    aws = aws.edge
  }

  name               = var.name
  description        = var.description
  cluster_id         = var.cluster_id
  organization_id    = var.organization_id
  control_plane_mode = "NATIVE"
  region             = data.aws_region.current.region
  zones              = local.zones
  vpc_cidr           = var.vpc_cidr
  vpc_id             = var.peered ? aws_vpc.peered[0].id : null
  subnet_ids         = var.peered ? aws_subnet.peered[*].id : null
  vpc_peered         = var.peered

  edge_configurations             = var.edge_configurations
  default_edge_configuration_name = var.default_edge_configuration_name
  tags                            = var.tags

  depends_on = [
    aws_route.main_to_peered,
    aws_route.peered_nat,
    aws_route.peered_to_main,
  ]
}

resource "aws_security_group_rule" "peered_from_main" {
  count    = var.peered ? 1 : 0
  provider = aws.edge

  type              = "ingress"
  security_group_id = module.edge_location.aws_resources.security_group_id
  protocol          = "udp"
  from_port         = 6081
  to_port           = 6081
  cidr_blocks       = [var.main_vpc_cidr]
  description       = "Allow Geneve traffic from the main EKS VPC"
}
