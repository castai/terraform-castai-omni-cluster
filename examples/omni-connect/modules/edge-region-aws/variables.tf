variable "name" {
  description = "Name of the native edge location"
  type        = string

  validation {
    condition     = can(regex("^[a-z]([-a-z0-9]*[a-z0-9])?$|^$", substr(var.name, 0, 30)))
    error_message = "name must produce a valid CAST AI name after truncation to 30 characters"
  }
}

variable "description" {
  description = "Description of the native edge location"
  type        = string
}

variable "cluster_id" {
  description = "CAST AI Omni cluster ID"
  type        = string
}

variable "organization_id" {
  description = "CAST AI organization ID"
  type        = string
}

variable "zones" {
  description = "Explicit availability zones"
  type        = list(string)

  validation {
    condition     = length(var.zones) > 0
    error_message = "At least one availability zone is required."
  }
}

variable "edge_configurations" {
  description = "Edge configurations passed to the AWS edge-location module"
  type = map(object({
    name               = optional(string)
    boot_disk_size_gib = number
    tags               = map(string)
  }))
}

variable "default_edge_configuration_name" {
  description = "Name of the default edge configuration"
  type        = string

  validation {
    condition     = var.default_edge_configuration_name == "" || can(var.edge_configurations[var.default_edge_configuration_name])
    error_message = "default_edge_configuration_name must match a key in edge_configurations."
  }
}

variable "peered" {
  description = "Create an edge VPC and optionally peer it with the main EKS VPC"
  type        = bool
  default     = true
}

variable "vpc_cidr" {
  description = "CIDR for the peered edge-location VPC"
  type        = string
}

variable "main_vpc_id" {
  description = "ID of the main EKS VPC"
  type        = string
}

variable "main_vpc_cidr" {
  description = "CIDR of the main EKS VPC"
  type        = string
}

variable "main_route_table_ids" {
  description = "EKS VPC route tables that need routes to the edge VPC"
  type        = list(string)
}

variable "main_cluster_security_group_id" {
  description = "Main EKS control-plane security group"
  type        = string
}

variable "main_node_security_group_id" {
  description = "Main EKS managed-node security group"
  type        = string
}

variable "tags" {
  description = "Tags applied to AWS resources"
  type        = map(string)
  default     = {}
}
