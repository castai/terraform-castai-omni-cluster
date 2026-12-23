variable "storage_provider" {
  description = "Default storage class for the control-plane PostgreSQL instance"
  type        = string
  default     = "premium-rwo"
}

variable "omni_connect" {
  description = "Omni-Connect networking and optional GKE overrides"
  type = object({
    storage_provider = optional(string)
    virtual_nodes    = optional(bool)
  })
}
