data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  aws_azs = slice(data.aws_availability_zones.available.names, 0, 2)

  # Private subnets for Omni edge nodes; public subnet hosts the NAT gateway.
  aws_private_subnet_cidrs = [
    cidrsubnet(var.aws_vpc_cidr, 4, 0), # 10.20.0.0/20
    cidrsubnet(var.aws_vpc_cidr, 4, 1), # 10.20.16.0/20
  ]
  aws_public_subnet_cidr = cidrsubnet(var.aws_vpc_cidr, 4, 15) # 10.20.240.0/20
}

resource "aws_vpc" "edge" {
  cidr_block           = var.aws_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.name_prefix}-edge"
  }
}

resource "aws_internet_gateway" "edge" {
  vpc_id = aws_vpc.edge.id

  tags = {
    Name = "${var.name_prefix}-edge-igw"
  }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.edge.id
  cidr_block              = local.aws_public_subnet_cidr
  availability_zone       = local.aws_azs[0]
  map_public_ip_on_launch = true

  tags = {
    Name = "${var.name_prefix}-edge-public-${local.aws_azs[0]}"
  }
}

resource "aws_subnet" "private" {
  count = length(local.aws_azs)

  vpc_id            = aws_vpc.edge.id
  cidr_block        = local.aws_private_subnet_cidrs[count.index]
  availability_zone = local.aws_azs[count.index]

  tags = {
    Name = "${var.name_prefix}-edge-private-${local.aws_azs[count.index]}"
  }
}

resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "${var.name_prefix}-edge-nat"
  }

  depends_on = [aws_internet_gateway.edge]
}

# Single NAT gateway (AZ0) on purpose for this PoC: the NAT path only carries
# image pulls and CAST AI API egress, never Omni/WireGuard traffic (that goes
# over the VPN). Edge nodes in the second AZ pay cross-AZ NAT traffic, and the
# gateway is a SPOF for egress — multi-AZ edge deployments should add one NAT
# gateway (and public subnet) per AZ.
resource "aws_nat_gateway" "edge" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public.id

  tags = {
    Name = "${var.name_prefix}-edge-nat"
  }

  depends_on = [aws_internet_gateway.edge]
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.edge.id

  tags = {
    Name = "${var.name_prefix}-edge-public"
  }
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.edge.id
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.edge.id

  tags = {
    Name = "${var.name_prefix}-edge-private"
  }
}

resource "aws_route" "private_nat" {
  route_table_id         = aws_route_table.private.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.edge.id
}

resource "aws_route_table_association" "private" {
  count = length(aws_subnet.private)

  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private.id
}
