check "reserved_cidrs_required_for_gke" {
  assert {
    condition     = var.k8s_provider != "gke" || (var.reserved_subnet_cidrs != null && length(var.reserved_subnet_cidrs) > 0)
    error_message = "'reserved_subnet_cidrs' must be provided for GKE cluster. You should set at least the node subnet CIDR used by GKE"
  }
}

resource "terraform_data" "pod_cidr_validation" {
  lifecycle {
    precondition {
      condition     = (var.pod_cidr != null) != (var.pod_cidrs != null)
      error_message = "Provide exactly one of 'pod_cidr' (deprecated) or 'pod_cidrs'."
    }

    precondition {
      condition     = var.pod_cidrs == null || length(var.pod_cidrs) > 0
      error_message = "'pod_cidrs' list cannot be empty if provided."
    }

    precondition {
      condition     = var.install_omni_connect || var.namespace == null || var.namespace == local.omni_standard_namespace
      error_message = "When install_omni_connect is false, namespace must be omitted or set to castai-omni."
    }
  }
}

# GKE-specific Liqo Helm chart configuration
module "liqo_helm_values_gke" {
  count  = var.k8s_provider == "gke" ? 1 : 0
  source = "./modules/gke"

  cluster_name          = var.cluster_name
  api_server_address    = var.api_server_address
  pod_cidrs             = local.pod_cidrs
  service_cidr          = var.service_cidr
  reserved_subnet_cidrs = var.reserved_subnet_cidrs
  ipam_pools            = var.ipam_pools
  ipam_external_cidr    = var.ipam_external_cidr
  ipam_internal_cidr    = var.ipam_internal_cidr

  depends_on = [terraform_data.pod_cidr_validation]
}

# EKS-specific Liqo Helm chart configuration
module "liqo_helm_values_eks" {
  count  = var.k8s_provider == "eks" ? 1 : 0
  source = "./modules/eks"

  cluster_name          = var.cluster_name
  api_server_address    = var.api_server_address
  pod_cidrs             = local.pod_cidrs
  service_cidr          = var.service_cidr
  reserved_subnet_cidrs = var.reserved_subnet_cidrs
  ipam_pools            = var.ipam_pools
  ipam_external_cidr    = var.ipam_external_cidr
  ipam_internal_cidr    = var.ipam_internal_cidr

  depends_on = [terraform_data.pod_cidr_validation]
}

# AKS-specific Liqo Helm chart configuration
module "liqo_helm_values_aks" {
  count  = var.k8s_provider == "aks" ? 1 : 0
  source = "./modules/aks"

  cluster_name          = var.cluster_name
  api_server_address    = var.api_server_address
  pod_cidrs             = local.pod_cidrs
  service_cidr          = var.service_cidr
  reserved_subnet_cidrs = var.reserved_subnet_cidrs
  ipam_pools            = var.ipam_pools
  ipam_external_cidr    = var.ipam_external_cidr
  ipam_internal_cidr    = var.ipam_internal_cidr

  depends_on = [terraform_data.pod_cidr_validation]
}

locals {
  # omni-provisioner and omni-agent require castai-omni in the standard flow.
  omni_standard_namespace = "castai-omni"
  omni_namespace = (
    var.install_omni_connect
    ? coalesce(var.namespace, "castai-agent")
    : local.omni_standard_namespace
  )
  omni_agent_release      = "castai-omni-agent"
  omni_agent_chart        = "omni-agent"
  castai_helm_repository  = "https://castai.github.io/helm-charts"
  castai_agent_secret_ref = "castai-omni-agent-token"

  pod_cidrs = var.pod_cidr != null ? [var.pod_cidr] : var.pod_cidrs

  storage_provider      = var.storage_provider != null ? var.storage_provider : (var.k8s_provider == "gke" ? "premium-rwo" : (var.k8s_provider == "eks" ? "gp3" : ""))
  loadbalancer_provider = var.loadbalancer_provider != null ? var.loadbalancer_provider : (var.k8s_provider == "gke" ? "gke" : (var.k8s_provider == "eks" ? "external" : (var.k8s_provider == "aks" ? "aks" : "")))

  # Select the appropriate yaml_values based on k8s_provider
  liqo_yaml_values = merge(
    { for v in module.liqo_helm_values_gke : "gke" => v.liqo_yaml_values },
    { for v in module.liqo_helm_values_eks : "eks" => v.liqo_yaml_values },
    { for v in module.liqo_helm_values_aks : "aks" => v.liqo_yaml_values },
  )
}

locals {
  helm_yaml_values = {
    castai = {
      apiUrl          = var.api_url
      grpcAddr        = var.kvisor_grpc_url
      apiKeySecretRef = local.castai_agent_secret_ref
      organizationID  = var.organization_id
      clusterID       = var.cluster_id
      clusterName     = var.cluster_name
    }
    liqo = local.liqo_yaml_values[var.k8s_provider].liqo
    edgeCluster = {
      storageProvider      = local.storage_provider
      loadBalancerProvider = local.loadbalancer_provider
    }
  }
}

resource "terraform_data" "omni_connect_configuration" {
  count = var.install_omni_connect ? 1 : 0

  lifecycle {
    precondition {
      condition = var.omni_connect != null && alltrue([
        for value in [
          var.omni_connect.chart.repository,
          var.omni_connect.chart.version,
          var.omni_connect.chart.cluster_agent_image.repository,
          var.omni_connect.chart.cluster_agent_image.tag,
          var.omni_connect.chart.node_agent_image.repository,
          var.omni_connect.chart.node_agent_image.tag,
        ] : trimspace(value) != ""
      ])
      error_message = "When install_omni_connect is true, omni_connect and its chart repository/version and both agent image repositories/tags must be provided and non-empty."
    }

    precondition {
      condition     = try(var.omni_connect.kubelet_aws, null) == null || try(trimspace(var.omni_connect.kubelet_aws.node_role_arn), "") != ""
      error_message = "On EKS, omni_connect.kubelet_aws.node_role_arn must not be empty when this block is supplied."
    }

  }
}

resource "kubernetes_namespace_v1" "omni" {
  metadata {
    name = local.omni_namespace
  }
}

# Secret with API token for GitOps (when skip_helm = true)
resource "kubernetes_secret_v1" "api_token" {
  metadata {
    name      = local.castai_agent_secret_ref
    namespace = local.omni_namespace
  }

  data = {
    "CASTAI_AGENT_TOKEN" = var.api_token
  }

  depends_on = [kubernetes_namespace_v1.omni]
}

module "omni_connect" {
  count  = var.install_omni_connect ? 1 : 0
  source = "./modules/omni-connect"

  k8s_provider     = var.k8s_provider
  namespace        = local.omni_namespace
  storage_provider = local.storage_provider
  skip_helm        = var.skip_helm
  omni_connect     = var.omni_connect

  depends_on = [
    kubernetes_namespace_v1.omni,
    terraform_data.omni_connect_configuration,
  ]
}

# CAST AI Omni Agent Helm Release
resource "helm_release" "omni_agent" {
  count = var.skip_helm || var.install_omni_connect ? 0 : 1

  name             = local.omni_agent_release
  repository       = local.castai_helm_repository
  chart            = local.omni_agent_chart
  version          = var.omni_agent_chart_version
  namespace        = local.omni_namespace
  create_namespace = false
  cleanup_on_fail  = true
  wait             = true

  values = concat(
    [yamlencode(local.helm_yaml_values)],
    var.omni_agent_helm_values != null ? [yamlencode(var.omni_agent_helm_values)] : []
  )

  depends_on = [kubernetes_secret_v1.api_token]
}

# Enabling CAST AI Omni functionality for a given cluster
resource "castai_omni_cluster" "this" {
  cluster_id      = var.cluster_id
  organization_id = var.organization_id

  status = {
    provisioning_mode  = var.install_omni_connect ? "NATIVE" : "VIRTUALNODE"
    omni_agent_version = var.install_omni_connect ? null : var.omni_agent_chart_version
    pod_cidr           = join(",", local.pod_cidrs)
  }

  depends_on = [helm_release.omni_agent, module.omni_connect]
}

# ConfigMap with helm values for GitOps (when skip_helm = true)
resource "kubernetes_config_map_v1" "helm_values" {
  count = var.skip_helm ? 1 : 0

  metadata {
    name      = "castai-omni-helm-values"
    namespace = local.omni_namespace
  }

  data = merge(
    var.install_omni_connect ? {} : {
      "omni-agent.repository" = local.castai_helm_repository
      "omni-agent.chart"      = local.omni_agent_chart
      "values.yaml"           = yamlencode(local.helm_yaml_values)
    },
    var.install_omni_connect ? {
      "omni-connect.repository"  = module.omni_connect[0].chart.repository
      "omni-connect.chart"       = module.omni_connect[0].chart.name
      "omni-connect.version"     = module.omni_connect[0].chart.version
      "omni-connect-values.yaml" = yamlencode(module.omni_connect[0].helm_values)
    } : {},
    var.install_omni_connect && module.omni_connect[0].overrides != null ? {
      "omni-connect-overrides.yaml" = yamlencode(module.omni_connect[0].overrides)
    } : {},
  )

  depends_on = [kubernetes_namespace_v1.omni]
}

# The resource name is retained for backward compatibility with existing Terraform state.
resource "kubernetes_labels" "castai_agent_ns_offloading_label" {
  count       = var.install_omni_connect ? 0 : 1
  api_version = "v1"
  kind        = "Namespace"

  metadata {
    name = local.omni_namespace
  }

  labels = {
    "omni.cast.ai/enable-scheduling-local-only" = "true"
  }

  depends_on = [helm_release.omni_agent]
}
