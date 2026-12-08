resource "castai_eks_clusterid" "this" {
  account_id   = data.aws_caller_identity.current.account_id
  region       = var.region
  cluster_name = aws_eks_cluster.omni.name
}

resource "castai_eks_user_arn" "this" {
  cluster_id = castai_eks_clusterid.this.id
}

module "castai_eks_role_iam" {
  source  = "castai/eks-role-iam/castai"
  version = "~> 2.0"

  aws_account_id     = data.aws_caller_identity.current.account_id
  aws_cluster_region = var.region
  aws_cluster_name   = aws_eks_cluster.omni.name
  aws_cluster_vpc_id = aws_vpc.omni.id

  castai_user_arn = castai_eks_user_arn.this.arn

  create_iam_resources_per_cluster = true
}

# Allow CAST AI provisioned cloud nodes to join the EKS cluster.
resource "aws_eks_access_entry" "castai" {
  cluster_name  = aws_eks_cluster.omni.name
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
  aws_cluster_name    = aws_eks_cluster.omni.name
  aws_assume_role_arn = module.castai_eks_role_iam.role_arn
  install_live        = false
  install_live_cni    = false

  default_node_configuration = module.castai_eks_cluster.castai_node_configurations["default"]

  node_configurations = {
    default = {
      subnets = aws_subnet.public[*].id
      security_groups = [
        aws_eks_cluster.omni.vpc_config[0].cluster_security_group_id,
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
      enabled = true
      cpu = {
        min_cores = 1
        # Headroom for multi-GPU / large g7e/p5 edge nodes.
        max_cores = 128
      }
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

# Register OMNI without installing omni-agent. omni-connect is installed by
# helm_release.omni and native edges join its in-cluster control plane.
resource "castai_omni_cluster" "this" {
  cluster_id      = module.castai_eks_cluster.cluster_id
  organization_id = module.castai_eks_cluster.organization_id

  status = {
    provisioning_mode = "NATIVE"
    pod_cidr          = local.vpc_cidr
  }

  depends_on = [helm_release.omni]
}

module "castai_edge_location" {
  source  = "castai/omni-edge-location-aws/castai"
  version = "~> 2.6"

  providers = {
    aws = aws.edge
  }

  name               = "${var.cluster_name}-edge"
  description        = "Native omni-connect edge location for the EKS demo"
  cluster_id         = castai_omni_cluster.this.id
  organization_id    = castai_omni_cluster.this.organization_id
  region             = var.edge_region
  control_plane_mode = "NATIVE"

  # The module creates private subnets and NAT for autoscaled native edges.
  # The manual edge VM keeps its original default-VPC network.
  zones = local.edge_location_zones

  # Native / virtual-node mode: standalone DRA runs on the main EKS cluster
  # (see install-nvidia-gpu.sh). No edge-location GPU addons required.

  edge_configurations = {
    default = {
      name               = "ubuntu-24-04"
      #image_id           = module.edge.image_id
      boot_disk_size_gib = 150
      tags = {
        ManagedBy = "terraform"
      }
    }
  }
  default_edge_configuration_name = "default"

  tags = {
    ManagedBy = "terraform"
  }

  depends_on = [castai_omni_cluster.this]
}

# Europe native edge for RTX MIG GPU DRA (no manual join VM).
# MIG partitions are applied at boot via edge user_data (no GPU Operator).
module "castai_edge_location_eu" {
  source  = "castai/omni-edge-location-aws/castai"
  version = "~> 2.6"

  providers = {
    aws = aws.edge_eu
  }

  name               = "${var.cluster_name}-edge-eu"
  description        = "Native omni-connect Europe edge for RTX MIG GPU DRA (g7/g7e)"
  cluster_id         = castai_omni_cluster.this.id
  organization_id    = castai_omni_cluster.this.organization_id
  region             = var.edge_mig_region
  control_plane_mode = "NATIVE"

  zones = local.edge_mig_location_zones

  edge_configurations = {
    default = {
      name               = "ubuntu-24-04-rtx-mig"
      boot_disk_size_gib = 150
      tags = {
        ManagedBy = "terraform"
      }
      # g7: 2x 1g.16gb (RTX PRO 4500). g7e: 4x 1g.24gb (RTX PRO 6000).
      user_data_base64 = base64encode(file("${path.module}/edge-mig-userdata.sh"))
    }
  }
  default_edge_configuration_name = "default"

  tags = {
    ManagedBy = "terraform"
  }

  depends_on = [castai_omni_cluster.this]
}

resource "castai_node_template" "omni_edge" {
  cluster_id       = module.castai_eks_cluster.cluster_id
  name             = "omni-connect-edge"
  is_enabled       = true
  configuration_id = module.castai_eks_cluster.castai_node_configurations["default"]
  should_taint     = false

  edge_location_config {
    edge_location_id = module.castai_edge_location.edge_location_id
    edge_config_id   = module.castai_edge_location.edge_configuration_ids["default"]
  }

  # constraints.azs is validated against the main EKS region, not edge regions.
  # Native edge placement is constrained by module.castai_edge_location.zones.
  constraints {
    on_demand     = true
    spot          = false
    architectures = ["amd64"]
    min_cpu       = 2
    max_cpu       = 8
    min_memory    = 4096
    max_memory    = 32768
  }

  depends_on = [module.castai_eks_cluster, module.castai_edge_location]
}
