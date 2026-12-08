# DRA GPU node configuration + placement templates.
# Cast AI labels DRA GPU nodes with nvidia.com/gpu.dra=true (and may set
# nvidia.com/gpu.present=false). Install standalone DRA first (install-nvidia-gpu.sh).
# EU edge MIG is applied by the edge AMI cloud-init (no example user_data script).

resource "castai_node_configuration" "dra_gpu" {
  cluster_id     = module.castai_eks_cluster.cluster_id
  name           = "dra-gpu"
  disk_cpu_ratio = 0
  min_disk_size  = 100
  subnets        = aws_subnet.public[*].id
  tags = {
    ManagedBy = "terraform"
  }

  eks {
    instance_profile_arn = module.castai_eks_role_iam.instance_profile_arn
    security_groups = [
      aws_eks_cluster.omni.vpc_config[0].cluster_security_group_id,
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
    edge_location_id = module.castai_edge_location.edge_location_id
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
    module.castai_edge_location,
  ]
}

# 3) EU native edge — RTX MIG only (partitions from edge AMI cloud-init).
resource "castai_node_template" "dra_eu_edge_mig" {
  cluster_id       = module.castai_eks_cluster.cluster_id
  name             = "dra-eu-edge-mig"
  is_enabled       = true
  configuration_id = castai_node_configuration.dra_gpu.id
  should_taint     = true

  edge_location_config {
    edge_location_id = module.castai_edge_location_eu.edge_location_id
    edge_config_id   = module.castai_edge_location_eu.edge_configuration_ids["default"]
  }

  # On-demand only (see dra_us_edge).
  constraints {
    on_demand           = true
    spot                = false
    use_spot_fallbacks  = false
    is_gpu_only         = true
    architectures       = ["amd64"]
    os                  = ["linux"]
    burstable_instances = "disabled"

    # RTX MIG only: g7 (RTX PRO 4500 → 1g.16gb), g7e (RTX PRO 6000 → 1g.24gb).
    instance_families {
      include = ["g7", "g7e"]
    }
  }

  depends_on = [
    castai_node_configuration.dra_gpu,
    module.castai_edge_location_eu,
  ]
}

# 4) Spot-only across main EKS region + US edge + EU edge.
# Autoscaler may place in any associated location; EU uses the RTX MIG edge config.
resource "castai_node_template" "spot_only_main_and_edge" {
  cluster_id       = module.castai_eks_cluster.cluster_id
  name             = "spot-only-main-and-edge"
  is_enabled       = true
  configuration_id = castai_node_configuration.dra_gpu.id
  should_taint     = true

  edge_location_config {
    edge_location_id = module.castai_edge_location.edge_location_id
    edge_config_id   = module.castai_edge_location.edge_configuration_ids["default"]
  }

  edge_location_config {
    edge_location_id = module.castai_edge_location_eu.edge_location_id
    edge_config_id   = module.castai_edge_location_eu.edge_configuration_ids["default"]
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
      include = ["g5", "g6", "g7", "g7e"]
    }
  }

  depends_on = [
    castai_node_configuration.dra_gpu,
    module.castai_edge_location,
    module.castai_edge_location_eu,
  ]
}
