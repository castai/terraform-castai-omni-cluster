locals {
  kubelet_aws = {
    for key, value in {
      nodeRoleARN    = var.kubelet_node_role_arn
      clusterName    = coalesce(try(var.omni_connect.kubelet_aws.cluster_name, null), var.cluster_name)
      usernamePrefix = try(var.omni_connect.kubelet_aws.username_prefix, null)
      servingSigner  = coalesce(try(var.omni_connect.kubelet_aws.serving_signer, null), "beta.eks.amazonaws.com/app-serving")
      rbacGroup      = try(var.omni_connect.kubelet_aws.rbac_group, null)
      nodeIdentity   = coalesce(try(var.omni_connect.kubelet_aws.node_identity, null), true)
    } : key => value if value != null
  }

  helm_values = {
    controlPlane = merge(
      coalesce(try(var.omni_connect.workload_identity_aws, null), true) ? {
        workloadIdentity = {
          aws = true
        }
      } : {},
      try(trimspace(var.omni_connect.storage_provider != null ? var.omni_connect.storage_provider : var.storage_provider), "") == "" ? {} : {
        postgres = {
          persistence = {
            storageClass = var.omni_connect.storage_provider != null ? var.omni_connect.storage_provider : var.storage_provider
          }
        }
      }
    )

    omninet = {
      virtualNodes          = coalesce(var.omni_connect.virtual_nodes, true)
      kubeletProxyTokenAuth = true
      kubeletAWS            = local.kubelet_aws
    }
  }
}
