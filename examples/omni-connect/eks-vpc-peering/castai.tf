resource "castai_eks_clusterid" "this" {
  account_id   = data.aws_caller_identity.current.account_id
  region       = var.region
  cluster_name = aws_eks_cluster.main.name
}

resource "castai_eks_user_arn" "this" {
  cluster_id = castai_eks_clusterid.this.id
}

module "castai_eks_role_iam" {
  source  = "castai/eks-role-iam/castai"
  version = "~> 2.0"

  aws_account_id     = data.aws_caller_identity.current.account_id
  aws_cluster_region = var.region
  aws_cluster_name   = aws_eks_cluster.main.name
  aws_cluster_vpc_id = aws_vpc.main.id

  castai_user_arn = castai_eks_user_arn.this.arn

  create_iam_resources_per_cluster = true
}

# Allow CAST AI provisioned cloud nodes to join the EKS cluster.
resource "aws_eks_access_entry" "castai" {
  cluster_name  = aws_eks_cluster.main.name
  principal_arn = module.castai_eks_role_iam.instance_profile_role_arn
  type          = "EC2_LINUX"
}

module "castai_eks_cluster" {
  source  = "castai/eks-cluster/castai"
  version = "~> 20.0"

  api_url                = var.castai_api_url
  castai_api_token       = var.castai_api_token
  wait_for_cluster_ready = true

  aws_account_id      = data.aws_caller_identity.current.account_id
  aws_cluster_region  = var.region
  aws_cluster_name    = aws_eks_cluster.main.name
  aws_assume_role_arn = module.castai_eks_role_iam.role_arn
  install_live        = false
  install_live_cni    = false

  default_node_configuration = module.castai_eks_cluster.castai_node_configurations["default"]

  node_configurations = {
    default = {
      subnets = aws_subnet.private[*].id
      security_groups = [
        aws_eks_cluster.main.vpc_config[0].cluster_security_group_id,
      ]
      instance_profile_arn = module.castai_eks_role_iam.instance_profile_arn
      tags = {
        Name = "${var.cluster_name}-castai"
      }
    }
  }

  autoscaler_settings = {
    enabled     = true
    scoped_mode = false

    unschedulable_pods = {
      enabled                           = true
      partial_template_matching_enabled = false
    }

    node_downscaler = {
      empty_nodes_enabled = true
      empty_nodes_delay   = "300s"
    }

    cluster_limits = {
      enabled = false
    }
  }

  evictor_settings = {
    enabled                   = true
    dry_run                   = false
    aggressive_mode           = false
    scoped_mode               = false
    cycle_interval            = "1m"
    node_grace_period_minutes = 5
  }

  depends_on = [
    module.castai_eks_role_iam,
    aws_eks_access_entry.castai,
    aws_eks_access_policy_association.creator,
    aws_eks_addon.coredns,
    aws_eks_addon.kube_proxy,
  ]
}

resource "castai_node_template" "omni_edge" {
  cluster_id       = module.castai_eks_cluster.cluster_id
  name             = "omni-connect-edge"
  is_enabled       = true
  configuration_id = module.castai_eks_cluster.castai_node_configurations["default"]
  should_taint     = false

  dynamic "edge_location_config" {
    for_each = local.edge_locations
    content {
      edge_location_id = edge_location_config.value.edge_location_id
      edge_config_id   = edge_location_config.value.edge_configuration_ids["default"]
    }
  }

  # constraints.azs is validated against the main EKS region, not edge regions.
  # Native edge placement is constrained by each edge location's zones.
  constraints {
    on_demand     = true
    spot          = false
    architectures = ["amd64"]
    min_cpu       = 2
    max_cpu       = 8
    min_memory    = 4096
    max_memory    = 32768
  }

  depends_on = [module.castai_eks_cluster]
}


# DRA GPU node configuration + placement templates.
# Cast AI labels DRA GPU nodes with nvidia.com/gpu.dra=true (and may set
# nvidia.com/gpu.present=false). Install standalone DRA first (assets/install-nvidia-gpu.sh).

resource "castai_node_configuration" "dra_gpu" {
  cluster_id     = module.castai_eks_cluster.cluster_id
  name           = "dra-gpu"
  disk_cpu_ratio = 0
  min_disk_size  = 100
  subnets        = aws_subnet.private[*].id
  tags = {
    ManagedBy = "terraform"
  }

  eks {
    instance_profile_arn = module.castai_eks_role_iam.instance_profile_arn
    security_groups = [
      aws_eks_cluster.main.vpc_config[0].cluster_security_group_id,
    ]
    dns_cluster_ip = cidrhost(local.service_cidr, 10)
    # Bottlerocket works for L4/A10G/g7 DRA on the main cluster.
    eks_image_family = "bottlerocket"
  }

  depends_on = [module.castai_eks_cluster]
}

# 1) Main EKS region — whole GPU or MIG (if the instance exposes MIG devices).
resource "castai_node_template" "dra_main_region" {
  cluster_id       = module.castai_eks_cluster.cluster_id
  name             = "dra-main-region"
  is_enabled       = true
  configuration_id = castai_node_configuration.dra_gpu.id
  # Cast AI adds scheduling.cast.ai/node-template=dra-main-region taint/label.
  should_taint = true

  # No edge_location_config — main-cluster region only.
  constraints {
    on_demand           = true
    spot                = true
    use_spot_fallbacks  = true
    is_gpu_only         = true
    architectures       = ["amd64"]
    os                  = ["linux"]
    burstable_instances = "disabled"

    # Whole GPU DRA: g5 (A10G), g6 (L4), g7/g7e (RTX PRO without edge MIG userdata).
    instance_families {
      include = ["g5", "g6", "g7", "g7e"]
    }
  }

  depends_on = [castai_node_configuration.dra_gpu]
}

# 2) US native edge — whole GPU or MIG (US edge AMI does not force MIG partitions).
resource "castai_node_template" "dra_us_edge" {
  cluster_id       = module.castai_eks_cluster.cluster_id
  name             = "dra-us-edge"
  is_enabled       = true
  configuration_id = castai_node_configuration.dra_gpu.id
  should_taint     = true

  edge_location_config {
    edge_location_id = module.castai_edge_location_us_east_2.edge_location_id
  }

  # On-demand only: GPU spot capacity/quota is scarce.
  constraints {
    on_demand           = true
    spot                = false
    use_spot_fallbacks  = false
    is_gpu_only         = true
    architectures       = ["amd64"]
    os                  = ["linux"]
    burstable_instances = "disabled"

    instance_families {
      include = ["g5", "g6", "g7", "g7e"]
    }
  }

  depends_on = [
    castai_node_configuration.dra_gpu,
    module.castai_edge_location_us_east_2,
  ]
}

# 3) Spot-only across the main EKS region and all configured AWS edges.
# Autoscaler may place in any associated location.
resource "castai_node_template" "spot_only_main_and_edge" {
  cluster_id       = module.castai_eks_cluster.cluster_id
  name             = "spot-only-main-and-edge"
  is_enabled       = true
  configuration_id = castai_node_configuration.dra_gpu.id
  should_taint     = true

  dynamic "edge_location_config" {
    for_each = local.edge_locations
    content {
      edge_location_id = edge_location_config.value.edge_location_id
      edge_config_id   = edge_location_config.value.edge_configuration_ids["default"]
    }
  }

  constraints {
    on_demand           = false
    spot                = true
    use_spot_fallbacks  = true
    is_gpu_only         = true
    architectures       = ["amd64"]
    os                  = ["linux"]
    burstable_instances = "disabled"

    instance_families {
      include = ["g5", "g6"]
    }
  }

  depends_on = [castai_node_configuration.dra_gpu]
}
