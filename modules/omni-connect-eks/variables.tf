variable "cluster_name" {
  description = "EKS cluster name used for the external edge-kubelet identity"
  type        = string
}

variable "kubelet_node_role_arn" {
  description = "Resolved AWS IAM role ARN for the external EKS edge-kubelet identity"
  type        = string
  nullable    = false

  validation {
    condition     = trimspace(var.kubelet_node_role_arn) != ""
    error_message = "kubelet_node_role_arn must be non-empty."
  }
}

variable "storage_provider" {
  description = "Default storage class for the control-plane PostgreSQL instance"
  type        = string
  default     = "gp3"
}

variable "omni_connect" {
  description = "Omni-Connect storage, virtual node, and EKS identity overrides"
  type = object({
    storage_provider      = optional(string)
    virtual_nodes         = optional(bool)
    workload_identity_aws = optional(bool)
    kubelet_aws = optional(object({
      node_role_arn   = optional(string)
      cluster_name    = optional(string)
      username_prefix = optional(string)
      serving_signer  = optional(string)
      rbac_group      = optional(string)
      node_identity   = optional(bool, false)
    }))
  })
}
