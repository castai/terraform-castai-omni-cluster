locals {
  zones              = var.zones
  sanitized_name     = substr(var.name, 0, 35)
  resource_name      = "castai-omni-${local.sanitized_name}"
  edge_location_name = substr(var.name, 0, 30)
  common_tags = merge(var.tags, {
    Name                   = local.resource_name
    "cast-omni:cluster-id" = var.cluster_id
  })
  subnet_ids_map = {
    for index in range(length(local.zones)) : local.zones[index] => aws_subnet.peered[index].id
  }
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
  provider = aws.edge

  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = merge(var.tags, {
    Name = "${var.name}-vpc"
  })
}

resource "aws_internet_gateway" "peered" {
  provider = aws.edge

  vpc_id = aws_vpc.peered[0].id

  tags = merge(var.tags, {
    Name = "${var.name}-igw"
  })
}

resource "aws_subnet" "peered" {
  count    = length(local.zones)
  provider = aws.edge

  vpc_id            = aws_vpc.peered[0].id
  cidr_block        = local.peered_subnet_cidrs[count.index]
  availability_zone = local.zones[count.index]

  tags = merge(var.tags, {
    Name = "${var.name}-private-${local.zones[count.index]}"
  })
}

resource "aws_nat_gateway" "peered" {
  provider = aws.edge

  vpc_id            = aws_vpc.peered[0].id
  availability_mode = "regional"

  tags = merge(var.tags, {
    Name = "${var.name}-nat"
  })

  depends_on = [aws_internet_gateway.peered]
}

resource "aws_route_table" "peered" {
  provider = aws.edge

  vpc_id = aws_vpc.peered[0].id

  tags = merge(var.tags, {
    Name = "${var.name}-private"
  })
}

resource "aws_route" "peered_nat" {
  provider = aws.edge

  route_table_id         = aws_route_table.peered[0].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.peered[0].id
}

resource "aws_route_table_association" "peered" {
  count    = length(local.zones)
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

resource "aws_security_group" "main" {
  provider = aws.edge

  name        = local.resource_name
  description = "CAST AI security group for edge location ${local.resource_name}"
  vpc_id      = aws_vpc.peered[0].id

  ingress {
    description = "Allow all traffic within security group"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    self        = true
  }

  dynamic "ingress" {
    for_each = var.peered ? [var.main_vpc_cidr] : []
    content {
      description = "Allow Geneve traffic from the main EKS VPC"
      from_port   = 6081
      to_port     = 6081
      protocol    = "udp"
      cidr_blocks = [ingress.value]
    }
  }

  egress {
    description = "Allow all outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = local.common_tags
}

data "aws_caller_identity" "current" {
  provider = aws.edge
}

data "aws_availability_zone" "zones" {
  for_each = toset(local.zones)
  provider = aws.edge

  name = each.value
}

data "castai_omni_cluster" "this" {
  organization_id = var.organization_id
  cluster_id      = var.cluster_id
}

resource "aws_iam_role" "castai" {
  provider = aws.edge

  name = local.resource_name

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Federated = "accounts.google.com"
      }
      Action = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "accounts.google.com:sub"  = data.castai_omni_cluster.this.castai_oidc_config.gcp_service_account_unique_id
          "accounts.google.com:oaud" = "sts.amazonaws.com/${var.cluster_id}"
        }
      }
    }]
  })

  tags = local.common_tags
}

resource "aws_iam_policy" "castai" {
  provider = aws.edge

  name        = "CastaiOmniEdgeLocation-${local.sanitized_name}-Policy"
  description = "Policy for CAST AI Omni Edge Location with read and VM management permissions"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ec2:DescribeInstances",
          "ec2:DescribeImages",
          "ec2:DescribeVolumes",
          "ec2:DescribeSnapshots",
          "ec2:DescribeKeyPairs",
          "ec2:DescribeSecurityGroups",
          "ec2:DescribeSubnets",
          "ec2:DescribeVpcs",
          "ec2:DescribeNatGateways",
          "ec2:DescribeRouteTables",
          "ec2:DescribeAvailabilityZones",
          "ec2:DescribeInstanceTypes",
          "ec2:DescribeInstanceTypeOfferings",
          "ec2:DescribeTags",
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ec2:RunInstances",
          "ec2:TerminateInstances",
          "ec2:StartInstances",
          "ec2:StopInstances",
          "ec2:RebootInstances",
          "ec2:ModifyNetworkInterfaceAttribute",
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ec2:CreateVolume",
          "ec2:DeleteVolume",
          "ec2:AttachVolume",
          "ec2:DetachVolume",
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ec2:CreateTags",
          "ec2:DeleteTags",
        ]
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = ["iam:PassRole"]
        Resource = "*"
      },
    ]
  })

  tags = local.common_tags
}

resource "aws_iam_role_policy_attachment" "castai" {
  provider = aws.edge

  role       = aws_iam_role.castai.name
  policy_arn = aws_iam_policy.castai.arn
}

resource "castai_edge_location" "this" {
  name               = local.edge_location_name
  region             = data.aws_region.current.region
  cluster_id         = var.cluster_id
  organization_id    = var.organization_id
  control_plane_mode = "NATIVE"
  control_plane      = {}
  networking         = null
  liqo               = null
  description        = var.description
  addons             = null

  zones = [
    for zone in local.zones : {
      id   = data.aws_availability_zone.zones[zone].zone_id
      name = zone
    }
  ]

  aws = {
    account_id        = data.aws_caller_identity.current.account_id
    role_arn          = aws_iam_role.castai.arn
    instance_profile  = null
    vpc_id            = aws_vpc.peered[0].id
    vpc_cidr          = var.vpc_cidr
    vpc_peered        = var.peered
    security_group_id = aws_security_group.main.id
    subnet_ids        = local.subnet_ids_map
  }

  depends_on = [
    aws_iam_role_policy_attachment.castai,
    aws_route.main_to_peered,
    aws_route.peered_nat,
    aws_route.peered_to_main,
  ]
}

resource "castai_edge_configuration" "this" {
  for_each = var.edge_configurations

  organization_id  = var.organization_id
  cluster_id       = var.cluster_id
  edge_location_id = castai_edge_location.this.id
  name             = each.value.name

  cri = {}

  aws = {
    image_id           = null
    boot_disk_size_gib = each.value.boot_disk_size_gib
    tags               = each.value.tags
  }
}

resource "castai_edge_configuration_default" "this" {
  count = var.default_edge_configuration_name != "" ? 1 : 0

  organization_id  = var.organization_id
  cluster_id       = var.cluster_id
  edge_location_id = castai_edge_location.this.id
  configuration_id = castai_edge_configuration.this[var.default_edge_configuration_name].id
}
