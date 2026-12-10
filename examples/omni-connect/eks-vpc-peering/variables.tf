variable "region" {
  description = "Region for the EKS cluster"
  type        = string
  default     = "us-east-1"
}

variable "cluster_name" {
  type = string
}

variable "cluster_version" {
  description = "EKS Kubernetes version"
  type        = string
  default     = "1.36"
}

variable "cluster_nodes" {
  type    = number
  default = 2
}

variable "node_instance_type" {
  type    = string
  default = "m5.large"
}

variable "chart_version" {
  description = "omni-connect Helm chart version"
  type        = string
  default     = "1.0.0-rc.2"
}

variable "image_tag" {
  description = "omni-cluster-agent / omni-node-agent image tag"
  type        = string
  default     = "v1.0.0-rc.2"
}

variable "registry" {
  description = "HTTPS Helm repository URL for the omni-connect chart"
  type        = string
  default     = "https://castai.github.io/helm-charts"
}

variable "image_registry" {
  description = "Container registry for omni-cluster-agent / omni-node-agent"
  type        = string
  default     = "ghcr.io/castai/images"
}

variable "castai_api_token" {
  description = "CAST AI API token used to onboard the cluster and configure autoscaling"
  type        = string
  sensitive   = true
}

variable "castai_api_url" {
  description = "CAST AI API URL"
  type        = string
  default     = "https://api.cast.ai"
}
