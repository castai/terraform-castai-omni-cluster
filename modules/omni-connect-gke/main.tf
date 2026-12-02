locals {
  helm_values = {
    controlPlane = try(trimspace(coalesce(var.omni_connect.storage_provider, var.storage_provider)), "") == "" ? {} : {
      postgres = {
        persistence = {
          storageClass = coalesce(var.omni_connect.storage_provider, var.storage_provider)
        }
      }
    }

    omninet = {
      virtualNodes          = coalesce(var.omni_connect.virtual_nodes, false)
      kubeletProxyTokenAuth = false
    }
  }
}
