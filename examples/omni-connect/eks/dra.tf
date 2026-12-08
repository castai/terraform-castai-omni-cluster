# In-region (non-Omni) DRA / MIG GPU placement.
# Cast AI labels DRA GPU nodes with nvidia.com/gpu.dra=true and publishes
# ResourceSlices; install GPU Operator with managed DRA first (install-nvidia-gpu.sh).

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
    # Bottlerocket: required for A100 MIG+DRA; also works for L4/A10G DRA.
    # Docs: Bottlerocket OS 1.63+; AL2023 A100 MIG+DRA is unsupported.
    eks_image_family = "bottlerocket"
  }

  depends_on = [module.castai_eks_cluster]
}

resource "castai_node_template" "dra_in_region" {
  cluster_id       = module.castai_eks_cluster.cluster_id
  name             = "dra-in-region"
  is_enabled       = true
  configuration_id = castai_node_configuration.dra_gpu.id
  # Cast AI adds scheduling.cast.ai/node-template=dra-in-region taint/label.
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

    # Whole GPU: g5 (A10G), g6 (L4). MIG-capable: p4d (A100), p5/p5e (H100).
    instance_families {
      include = ["g5", "g6", "p4d", "p5", "p5e", "p5en"]
    }
  }

  depends_on = [castai_node_configuration.dra_gpu]
}

# DRA / MIG GPU placement on the NATIVE edge location.
resource "castai_node_template" "dra_edge" {
  cluster_id       = module.castai_eks_cluster.cluster_id
  name             = "dra-edge"
  is_enabled       = true
  configuration_id = castai_node_configuration.dra_gpu.id
  should_taint     = true

  edge_location_config {
    edge_location_id = module.castai_edge_location.edge_location_id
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
      include = ["g5", "g6", "p4d", "p5", "p5e", "p5en"]
    }
  }

  depends_on = [
    castai_node_configuration.dra_gpu,
    module.castai_edge_location,
  ]
}
