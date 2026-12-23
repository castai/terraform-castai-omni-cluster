locals {
  kubelet_aws = {
    for key, value in {
      nodeRoleARN    = try(var.omni_connect.kubelet_aws.node_role_arn, null)
      clusterName    = try(var.omni_connect.kubelet_aws.cluster_name, null)
      usernamePrefix = try(var.omni_connect.kubelet_aws.username_prefix, null)
      servingSigner  = try(var.omni_connect.kubelet_aws.serving_signer, null)
      rbacGroup      = try(var.omni_connect.kubelet_aws.rbac_group, null)
      nodeIdentity   = try(var.omni_connect.kubelet_aws.node_identity, null)
    } : key => value if value != null
  }

  helm_values = {
    controlPlane = merge(
      try(trimspace(var.omni_connect.storage_provider != null ? var.omni_connect.storage_provider : var.storage_provider), "") == "" ? {} : {
        postgres = {
          persistence = {
            storageClass = var.omni_connect.storage_provider != null ? var.omni_connect.storage_provider : var.storage_provider
          }
        }
      },
      coalesce(try(var.omni_connect.workload_identity_aws, null), false) ? {
        workloadIdentity = {
          aws = true
        }
      } : {},
    )

    omninet = merge(
      {
        virtualNodes          = coalesce(var.omni_connect.virtual_nodes, false)
        kubeletProxyTokenAuth = false
      },
      length(local.kubelet_aws) == 0 ? {} : { kubeletAWS = local.kubelet_aws },
    )
  }
}
