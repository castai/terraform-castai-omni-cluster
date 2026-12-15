# =============================================================================
# CAST AI: onboard GKE, enable Omni (VIRTUALNODE / omni-agent), AWS SHARED edge
# =============================================================================

module "castai_gke_iam" {
  source  = "castai/gke-iam/castai"
  version = "~> 0.5"

  project_id       = var.gcp_project_id
  gke_cluster_name = google_container_cluster.gke.name
}

resource "castai_gke_cluster" "this" {
  project_id                 = var.gcp_project_id
  location                   = var.gcp_zone
  name                       = google_container_cluster.gke.name
  credentials_json           = module.castai_gke_iam.private_key
  delete_nodes_on_disconnect = var.delete_nodes_on_disconnect

  depends_on = [google_container_cluster.gke]
}

# castai-agent + cluster-controller execute ScheduleClusterAction creates
# (including EdgeCluster CRs for SHARED edges). omni-agent alone is not enough.
# The repo root module (source = "../..") installs ONLY omni-agent, in the
# castai-omni namespace, so these are the only Terraform-managed
# castai-agent / cluster-controller releases — no double-install.
# Both are gated on skip_helm so GitOps users really get zero Helm resources.
resource "helm_release" "castai_agent" {
  count = var.skip_helm ? 0 : 1

  name             = "castai-agent"
  repository       = "https://castai.github.io/helm-charts"
  chart            = "castai-agent"
  version          = "0.167.3"
  namespace        = "castai-agent"
  create_namespace = true
  wait             = true
  cleanup_on_fail  = true
  timeout          = 600

  set = [
    {
      # Single-node PoC: avoid pending replicas from pod anti-affinity.
      name  = "replicaCount"
      value = "1"
    },
    {
      name  = "provider"
      value = "gke"
    },
    {
      name  = "createNamespace"
      value = "false"
    },
    {
      name  = "additionalEnv.STATIC_CLUSTER_ID"
      value = castai_gke_cluster.this.id
    },
    {
      name  = "apiURL"
      value = var.castai_api_url
    },
  ]

  set_sensitive = [
    {
      name  = "apiKey"
      value = castai_gke_cluster.this.cluster_token
    },
  ]

  depends_on = [castai_gke_cluster.this]
}

resource "helm_release" "castai_cluster_controller" {
  count = var.skip_helm ? 0 : 1

  name            = "cluster-controller"
  repository      = "https://castai.github.io/helm-charts"
  chart           = "castai-cluster-controller"
  version         = "0.92.26"
  namespace       = "castai-agent"
  wait            = true
  cleanup_on_fail = true
  timeout         = 600

  set = [
    {
      # Single-node PoC: avoid pending replicas from pod anti-affinity.
      name  = "replicas"
      value = "1"
    },
    {
      # Replace in place so a second replica is never scheduled on one node.
      name  = "updateStrategy.rollingUpdate.maxSurge"
      value = "0"
    },
    {
      name  = "updateStrategy.rollingUpdate.maxUnavailable"
      value = "1"
    },
    {
      name  = "castai.clusterID"
      value = castai_gke_cluster.this.id
    },
    {
      name  = "castai.apiURL"
      value = var.castai_api_url
    },
  ]

  set_sensitive = [
    {
      name  = "castai.apiKey"
      value = castai_gke_cluster.this.cluster_token
    },
  ]

  depends_on = [helm_release.castai_agent]
}

# SHARED EdgeCluster CRs + k0smotron kubeconfigs live in castai-omni.
# omni-agent must run there too: CASTAI_AGENT_NAMESPACE == release namespace, and
# ELC only watches kubeconfig secrets in that namespace.
module "castai_omni_cluster" {
  source = "../.."

  k8s_provider    = "gke"
  api_url         = var.castai_api_url
  kvisor_grpc_url = var.kvisor_grpc_url
  api_token       = var.castai_api_token
  organization_id = castai_gke_cluster.this.organization_id
  cluster_id      = castai_gke_cluster.this.id
  cluster_name    = google_container_cluster.gke.name
  namespace       = "castai-omni"

  api_server_address    = "https://${google_container_cluster.gke.endpoint}"
  pod_cidrs             = local.gke_pod_cidrs
  service_cidr          = google_container_cluster.gke.services_ipv4_cidr
  reserved_subnet_cidrs = [google_compute_subnetwork.nodes.ip_cidr_range]

  skip_helm            = var.skip_helm
  install_omni_connect = false

  depends_on = [
    castai_gke_cluster.this,
    helm_release.castai_agent,
    helm_release.castai_cluster_controller,
  ]
}

# Root module still labels castai-agent; also pin castai-omni for local-only scheduling.
resource "kubernetes_labels" "castai_omni_ns_offloading_label" {
  api_version = "v1"
  kind        = "Namespace"

  metadata {
    name = "castai-omni"
  }

  labels = {
    "omni.cast.ai/enable-scheduling-local-only" = "true"
  }

  depends_on = [module.castai_omni_cluster]
}

# vpc_peered=true makes omni-provisioner set EndpointAccess=Private, so omni-agent
# annotates the GKE k0s and Liqo WireGuard LBs as Internal. Those internal LB IPs
# must be reachable from the edge VPC over the VPN.
module "castai_aws_edge_location" {
  source = "castai/omni-edge-location-aws/castai"
  # Pinned exactly: the private-endpoint behavior below (and the SG-ingress
  # assumption in aws_security_group_rule.edge_from_gcp) is verified against
  # this version only. Bump deliberately and re-verify.
  version = "2.6.0"

  cluster_id      = module.castai_omni_cluster.cluster_id
  organization_id = module.castai_omni_cluster.organization_id
  name            = var.edge_location_name
  description     = "AWS ${var.aws_region} SHARED edge (private Omni LBs) over Site-to-Site VPN to GKE ${var.gcp_region}"
  region          = var.aws_region
  zones           = local.aws_azs

  control_plane_mode = "SHARED"

  vpc_id     = aws_vpc.edge.id
  vpc_cidr   = var.aws_vpc_cidr
  subnet_ids = aws_subnet.private[*].id
  vpc_peered = true

  networking = {
    tunneled_cidrs = var.edge_tunneled_cidrs
  }

  tags = var.tags

  depends_on = [
    module.castai_omni_cluster,
    helm_release.castai_cluster_controller,
    aws_vpn_gateway_route_propagation.private,
    google_compute_router_peer.aws,
  ]
}

# Allow private traffic from the GKE VPC (and pod/service ranges) into the
# edge security group created by the CAST AI AWS edge-location module.
# Safe to append here: the pinned edge module (2.6.0) manages only self-ingress
# on this SG and exposes no input for external ingress rules, so it will never
# reconcile/delete this rule. Re-verify against the module before bumping it.
resource "aws_security_group_rule" "edge_from_gcp" {
  type              = "ingress"
  security_group_id = module.castai_aws_edge_location.aws_resources.security_group_id
  protocol          = "-1"
  from_port         = 0
  to_port           = 0
  cidr_blocks = [
    var.gcp_vpc_cidr,
    var.gcp_pods_cidr,
    var.gcp_services_cidr,
  ]
  description = "Allow all traffic from GKE VPC CIDRs over VPN"
}
