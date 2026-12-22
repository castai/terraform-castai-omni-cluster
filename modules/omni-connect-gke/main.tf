locals {
  helm_values = {
    controlPlane = try(trimspace(var.omni_connect.storage_provider != null ? var.omni_connect.storage_provider : var.storage_provider), "") == "" ? {} : {
      postgres = {
        persistence = {
          storageClass = var.omni_connect.storage_provider != null ? var.omni_connect.storage_provider : var.storage_provider
        }
      }
    }

    omninet = {
      virtualNodes          = coalesce(var.omni_connect.virtual_nodes, false)
      kubeletProxyTokenAuth = false
    }
  }
}
