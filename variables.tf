variable "k8s_provider" {
  description = "Kubernetes cloud provider (gke, eks, aks)"
  type        = string
  validation {
    condition     = contains(["gke", "eks", "aks"], var.k8s_provider)
    error_message = "Kubernetes provider must be one of: gke, eks, aks"
  }
}

variable "api_url" {
  description = "CAST AI API URL"
  type        = string
  default     = "https://api.cast.ai"
}

variable "kvisor_grpc_url" {
  description = "Kvisor gRPC URL"
  type        = string
  default     = "kvisor.prod-master.cast.ai:443"
}

variable "api_token" {
  description = "CAST AI API token (key) for authentication"
  type        = string
  sensitive   = true
}

variable "organization_id" {
  description = "CAST AI organization ID"
  type        = string
}

variable "cluster_id" {
  description = "CAST AI cluster ID to enable Omni functionality for"
  type        = string
}

variable "cluster_name" {
  description = "CAST AI cluster name"
  type        = string
}

variable "api_server_address" {
  description = "K8s API server address"
  type        = string
}

variable "pod_cidr" {
  description = "DEPRECATED: Please use 'pod_cidrs' instead. Pod CIDR for network configuration"
  type        = string
  default     = null
}

variable "pod_cidrs" {
  description = "List of Pod CIDRs for network configuration."
  type        = list(string)
  default     = null
}

variable "service_cidr" {
  description = "Service CIDR for network configuration"
  type        = string
}

variable "reserved_subnet_cidrs" {
  description = "List of reserved subnet CIDRs. On GKE and AKS (Azure CNI Overlay or Kubenet CNI) you should at least include the node subnet CIDR used by the cluster"
  type        = list(string)
  default     = []
}

variable "ipam_pools" {
  description = "Override Liqo IPAM network pools. If not set, defaults to private address space (RFC 1918)"
  type        = list(string)
  default     = null
}

variable "ipam_external_cidr" {
  description = "Override Liqo IPAM externalCIDR. If not set, it will be allocated automatically by Liqo"
  type        = string
  default     = null
}

variable "ipam_internal_cidr" {
  description = "Override Liqo IPAM internalCIDR. If not set, it will be allocated automatically by Liqo"
  type        = string
  default     = null
}

variable "omni_agent_chart_version" {
  description = "OMNI agent helm chart version"
  type        = string
  default     = "1.19.16"
}

variable "storage_provider" {
  description = "Storage provider (storageclass) for the edge clusters. If empty, they will be defaulted to `premium-rwo` for GKE and `gp3` for EKS"
  type        = string
  default     = null
}

variable "loadbalancer_provider" {
  description = "LoadBalancer provider for edge cluster (accepted values are `nlb` and `external` for EKS, `gke` for GKE and `aks` for AKS). If empty, it will be defaulted to `external` for EKS, `gke` for GKE and `aks` for AKS"
  type        = string
  default     = null
}

variable "omni_agent_helm_values" {
  description = "Override values for the omni-agent Helm release. When provided, these values are merged with the default computed values, with these taking precedence. Accepts any valid Helm values map."
  type        = any
  default     = null
}

variable "skip_helm" {
  description = "Skip installing any helm release; allows managing helm releases using GitOps"
  type        = bool
  default     = false
}

# tflint-ignore: terraform_unused_declarations
variable "cluster_region" {
  description = "Not used. This variable is kept for backwards compatibility, will be removed in the future."
  type        = string
  default     = ""
}

# tflint-ignore: terraform_unused_declarations
variable "cluster_zone" {
  description = "Not used. This variable is kept for backwards compatibility, will be removed in the future."
  type        = string
  default     = ""
}

variable "namespace" {
  description = "Kubernetes namespace used for CAST AI components"
  type        = string
  default     = "castai-agent"

  validation {
    condition     = trimspace(var.namespace) != ""
    error_message = "The namespace must not be empty."
  }
}

variable "create_namespace" {
  description = "Whether to create the Kubernetes namespace. Set to false to reuse an existing namespace without managing its lifecycle."
  type        = bool
  default     = true
}

variable "install_omni_connect" {
  description = "Install Omni-Connect and its self-hosted control plane instead of omni-agent and register the cluster with NATIVE"
  type        = bool
  default     = false
}

variable "kubelet_node_role_arn" {
  description = "AWS IAM role ARN for the external EKS edge-kubelet identity. Required when k8s_provider is eks and install_omni_connect is true. This is not a cluster-provisioning role, VM-provisioning role, or Tilt/WIF role."
  type        = string
  default     = null
}

variable "omni_connect" {
  description = "Omni-Connect chart and networking configuration, required when install_omni_connect is true"
  type = object({
    chart = object({
      repository          = string
      name                = optional(string, "omni-connect")
      version             = string
      cluster_agent_image = object({ repository = string, tag = string })
      node_agent_image    = object({ repository = string, tag = string })
    })
    public_url             = optional(string)
    use_api_key_secret_ref = optional(bool, true)
    cidr                   = optional(string, "100.127.0.0/16")
    cloud_cidrs            = optional(list(string), [])
    storage_provider       = optional(string)
    virtual_nodes          = optional(bool)
    workload_identity_aws  = optional(bool)
    kubelet_aws = optional(object({
      node_role_arn   = optional(string)
      cluster_name    = optional(string)
      username_prefix = optional(string)
      serving_signer  = optional(string)
      rbac_group      = optional(string)
      node_identity   = optional(bool, false)
    }))
    service = optional(object({
      type        = optional(string)
      annotations = optional(map(string))
    }))
    helm_values = optional(any)
  })
  default = null
}
