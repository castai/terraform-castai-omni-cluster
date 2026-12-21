mock_provider "castai" {}
mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "external" {}
mock_provider "null" {}

variables {
  k8s_provider          = "eks"
  api_token             = "test-only-token"
  organization_id       = "org-test"
  cluster_id            = "cluster-test"
  cluster_name          = "test-cluster"
  api_server_address    = "https://cluster.example.com"
  pod_cidrs             = ["10.244.0.0/16"]
  service_cidr          = "10.96.0.0/16"
  reserved_subnet_cidrs = ["10.0.0.0/16"]

  omni_connect = {
    chart = {
      repository = "oci://registry.example.com/charts"
      version    = "0.1.0-test"
      cluster_agent_image = {
        repository = "registry.example.com/castai/omni-cluster-agent"
        tag        = "0.1.0-test"
      }
      node_agent_image = {
        repository = "registry.example.com/castai/omni-node-agent"
        tag        = "0.1.0-test"
      }
    }
    public_url = "https://omni.example.com"
  }
}

run "disabled_by_default" {
  command = plan

  assert {
    condition     = length(module.omni_connect) == 0
    error_message = "Omni-Connect must not be installed when opt-in is absent"
  }

  assert {
    condition     = output.omni_connect_release == null
    error_message = "Disabled configuration must not return a Helm release"
  }

  assert {
    condition     = length(helm_release.omni_agent) == 1
    error_message = "The default configuration must preserve the omni-agent Helm release"
  }

  assert {
    condition     = castai_omni_cluster.this.status.provisioning_mode == "VIRTUALNODE"
    error_message = "The default configuration must register VIRTUALNODE"
  }

  assert {
    condition     = castai_omni_cluster.this.status.omni_agent_version == var.omni_agent_chart_version
    error_message = "The default configuration must preserve omni_agent_version"
  }
}

run "disabled_gitops" {
  command = plan

  variables {
    skip_helm = true
  }

  assert {
    condition     = !contains(keys(kubernetes_config_map_v1.helm_values[0].data), "omni-connect.chart")
    error_message = "The GitOps ConfigMap must remain unchanged when Omni-Connect is disabled"
  }

  assert {
    condition = (
      contains(keys(kubernetes_config_map_v1.helm_values[0].data), "omni-agent.repository") &&
      contains(keys(kubernetes_config_map_v1.helm_values[0].data), "omni-agent.chart") &&
      contains(keys(kubernetes_config_map_v1.helm_values[0].data), "values.yaml")
    )
    error_message = "The GitOps ConfigMap must preserve all omni-agent entries when Omni-Connect is disabled"
  }
}

run "enabled_eks" {
  command = plan

  variables {
    install_omni_connect = true
  }

  assert {
    condition     = length(module.omni_connect) == 1
    error_message = "Opt-in should instantiate the Omni-Connect module"
  }

  assert {
    condition     = module.omni_connect[0].helm_values.clusterAgent.image.tag == "0.1.0-test"
    error_message = "The explicitly selected cluster-agent image tag must be propagated"
  }

  assert {
    condition     = module.omni_connect[0].helm_values.controlPlane.publicURL == "https://omni.example.com"
    error_message = "The configured public control-plane URL must be propagated"
  }

  assert {
    condition     = module.omni_connect[0].helm_values.controlPlane.postgres.persistence.storageClass == "gp3"
    error_message = "EKS must default the control-plane database to gp3"
  }

  assert {
    condition     = module.omni_connect[0].helm_values.omninet.virtualNodes && module.omni_connect[0].helm_values.omninet.kubeletProxyTokenAuth
    error_message = "EKS must use virtual nodes and kubelet proxy token authentication"
  }

  assert {
    condition     = output.omni_connect_release.name == "castai-omni-connect"
    error_message = "Deployment without skip_helm must create the Omni-Connect release"
  }

  assert {
    condition     = length(helm_release.omni_agent) == 0
    error_message = "NATIVE onboarding must not install omni-agent concurrently"
  }

  assert {
    condition     = length(kubernetes_labels.castai_agent_ns_offloading_label) == 0
    error_message = "NATIVE onboarding must not create omni-agent-only namespace labels"
  }

  assert {
    condition     = castai_omni_cluster.this.status.provisioning_mode == "NATIVE"
    error_message = "NATIVE onboarding must register the correct provisioning mode"
  }

  assert {
    condition     = castai_omni_cluster.this.status.omni_agent_version == null
    error_message = "NATIVE onboarding must not send omni_agent_version"
  }

  assert {
    condition     = output.omni_connect_release.namespace == "castai-omni"
    error_message = "Omni-Connect must use the configured default namespace"
  }
}

run "enabled_custom_namespace" {
  command = plan

  variables {
    install_omni_connect = true
    namespace            = "platform-omni"
  }

  assert {
    condition     = kubernetes_namespace_v1.omni[0].metadata[0].name == "platform-omni"
    error_message = "The configured namespace must be used for the Omni-Connect resources"
  }

  assert {
    condition     = output.omni_connect_release.namespace == "platform-omni"
    error_message = "The configured namespace must be returned with the Omni-Connect release"
  }
}

run "reuse_existing_namespace" {
  command = plan

  variables {
    create_namespace = false
    namespace        = "platform-omni"
  }

  assert {
    condition     = length(kubernetes_namespace_v1.omni) == 0 && length(data.kubernetes_namespace_v1.omni) == 1
    error_message = "An existing namespace must be read without creating a managed namespace"
  }

  assert {
    condition     = data.kubernetes_namespace_v1.omni[0].metadata[0].name == "platform-omni"
    error_message = "The data source must read the configured existing namespace"
  }

  assert {
    condition     = kubernetes_secret_v1.api_token.metadata[0].namespace == "platform-omni"
    error_message = "The Omni Secret must be created in the existing namespace"
  }

  assert {
    condition     = helm_release.omni_agent[0].namespace == "platform-omni"
    error_message = "The Omni Agent must be installed in the existing namespace"
  }

  assert {
    condition     = kubernetes_labels.castai_agent_ns_offloading_label[0].metadata[0].name == "castai-agent"
    error_message = "The Omni scheduling label must continue to target the CAST AI agent namespace"
  }
}

run "create_namespace_by_default" {
  command = plan

  assert {
    condition     = length(kubernetes_namespace_v1.omni) == 1 && length(data.kubernetes_namespace_v1.omni) == 0
    error_message = "The default must preserve namespace creation for backward compatibility"
  }
}

run "reuse_castai_agent_namespace_for_omni_connect" {
  command = plan

  variables {
    install_omni_connect = true
    create_namespace     = false
    namespace            = "castai-agent"
  }

  assert {
    condition     = length(kubernetes_namespace_v1.omni) == 0 && length(data.kubernetes_namespace_v1.omni) == 1
    error_message = "Omni-Connect must be able to reuse the existing CAST AI agent namespace"
  }

  assert {
    condition     = output.omni_connect_release.namespace == "castai-agent"
    error_message = "Omni-Connect must be installed alongside the other CAST AI components"
  }

  assert {
    condition     = kubernetes_secret_v1.api_token.metadata[0].namespace == "castai-agent"
    error_message = "The Omni-Connect Secret must use the existing CAST AI agent namespace"
  }
}

run "enabled_gke" {
  command = plan

  variables {
    k8s_provider         = "gke"
    install_omni_connect = true
  }

  assert {
    condition     = module.omni_connect[0].helm_values.controlPlane.postgres.persistence.storageClass == "premium-rwo"
    error_message = "GKE must default the control-plane database to premium-rwo"
  }

  assert {
    condition     = !module.omni_connect[0].helm_values.omninet.virtualNodes && !module.omni_connect[0].helm_values.omninet.kubeletProxyTokenAuth
    error_message = "GKE must not inherit the EKS-specific virtual-node or token-auth settings"
  }
}

run "enabled_aks" {
  command = plan

  variables {
    k8s_provider         = "aks"
    install_omni_connect = true
  }

  assert {
    condition     = !contains(keys(module.omni_connect[0].helm_values.controlPlane), "postgres")
    error_message = "AKS must leave the control-plane database storage class unset"
  }

  assert {
    condition     = !module.omni_connect[0].helm_values.omninet.virtualNodes && !module.omni_connect[0].helm_values.omninet.kubeletProxyTokenAuth
    error_message = "AKS must not inherit the EKS-specific virtual-node or token-auth settings"
  }
}

run "enabled_gitops" {
  command = plan

  variables {
    install_omni_connect = true
    skip_helm            = true
  }

  assert {
    condition     = output.omni_connect_release == null
    error_message = "GitOps mode must not create a direct Helm release"
  }

  assert {
    condition = (
      !contains(keys(kubernetes_config_map_v1.helm_values[0].data), "omni-agent.repository") &&
      !contains(keys(kubernetes_config_map_v1.helm_values[0].data), "omni-agent.chart") &&
      !contains(keys(kubernetes_config_map_v1.helm_values[0].data), "values.yaml")
    )
    error_message = "NATIVE GitOps output must not contain omni-agent settings"
  }

  assert {
    condition     = kubernetes_config_map_v1.helm_values[0].data["omni-connect.chart"] == "omni-connect"
    error_message = "GitOps mode must export the chart name"
  }

  assert {
    condition     = kubernetes_config_map_v1.helm_values[0].data["omni-connect.version"] == "0.1.0-test"
    error_message = "GitOps mode must export the explicitly selected chart version"
  }

  assert {
    condition     = yamldecode(kubernetes_config_map_v1.helm_values[0].data["omni-connect-values.yaml"]).omninet.virtualNodes
    error_message = "GitOps and direct installation must share the provider-specific computed values"
  }

  assert {
    condition     = !contains(keys(yamldecode(kubernetes_config_map_v1.helm_values[0].data["omni-connect-values.yaml"]).omninet), "kubeletAWS")
    error_message = "GitOps and direct installation must share the provider-specific computed values"
  }
}

run "enabled_eks_kubelet_aws" {
  command = plan

  variables {
    install_omni_connect = true
    omni_connect = {
      chart = {
        repository = "oci://registry.example.com/charts"
        version    = "0.1.0-test"
        cluster_agent_image = {
          repository = "registry.example.com/castai/omni-cluster-agent"
          tag        = "0.1.0-test"
        }
        node_agent_image = {
          repository = "registry.example.com/castai/omni-node-agent"
          tag        = "0.1.0-test"
        }
      }
      kubelet_aws = {
        node_role_arn   = "arn:iam:role/omni-edge-test"
        cluster_name    = "test-cluster"
        serving_signer  = "beta.eks.amazonaws.com/app-serving"
        node_identity   = true
        username_prefix = "system:node:"
        rbac_group      = "system:nodes"
      }
    }
  }

  assert {
    condition     = module.omni_connect[0].helm_values.omninet.kubeletAWS.nodeRoleARN == "arn:iam:role/omni-edge-test"
    error_message = "The EKS node role ARN must be mapped to the chart's camelCase field"
  }

  assert {
    condition     = module.omni_connect[0].helm_values.omninet.kubeletAWS.servingSigner == "beta.eks.amazonaws.com/app-serving"
    error_message = "The optional EKS serving signer must be propagated"
  }

  assert {
    condition     = module.omni_connect[0].helm_values.omninet.kubeletAWS.nodeIdentity
    error_message = "The optional node identity setting must be propagated"
  }
}

run "enabled_missing_node_agent_repository" {
  command = plan

  variables {
    install_omni_connect = true
    omni_connect = {
      chart = {
        repository = "oci://registry.example.com/charts"
        version    = "0.1.0-test"
        cluster_agent_image = {
          repository = "registry.example.com/castai/omni-cluster-agent"
          tag        = "0.1.0-test"
        }
        node_agent_image = {
          repository = ""
          tag        = "0.1.0-test"
        }
      }
    }
  }

  expect_failures = [terraform_data.omni_connect_configuration]
}

run "enabled_null_configuration" {
  command = plan

  variables {
    install_omni_connect = true
    omni_connect         = null
  }

  expect_failures = [terraform_data.omni_connect_configuration]
}

run "enabled_missing_aws_role" {
  command = plan

  variables {
    install_omni_connect = true
    omni_connect = {
      chart = {
        repository = "oci://registry.example.com/charts"
        version    = "0.1.0-test"
        cluster_agent_image = {
          repository = "registry.example.com/castai/omni-cluster-agent"
          tag        = "0.1.0-test"
        }
        node_agent_image = {
          repository = "registry.example.com/castai/omni-node-agent"
          tag        = "0.1.0-test"
        }
      }
      kubelet_aws = {
        serving_signer = "beta.eks.amazonaws.com/app-serving"
      }
    }
  }

  expect_failures = [terraform_data.omni_connect_configuration]
}

run "enabled_overrides_direct" {
  command = plan

  variables {
    install_omni_connect = true
    omni_connect = {
      chart = {
        repository = "oci://registry.example.com/charts"
        version    = "0.1.0-test"
        cluster_agent_image = {
          repository = "registry.example.com/castai/omni-cluster-agent"
          tag        = "0.1.0-test"
        }
        node_agent_image = {
          repository = "registry.example.com/castai/omni-node-agent"
          tag        = "0.1.0-test"
        }
      }
      helm_values = {
        controlPlane = {
          logLevel = "debug"
        }
      }
    }
  }

  assert {
    condition = (
      length(module.omni_connect[0].values) == 2 &&
      strcontains(module.omni_connect[0].values[0], "registry.example.com/castai") &&
      strcontains(module.omni_connect[0].values[1], "debug")
    )
    error_message = "Direct Helm mode must render defaults then the user overrides in the same order"
  }
}

run "enabled_overrides_gitops" {
  command = plan

  variables {
    install_omni_connect = true
    skip_helm            = true
    omni_connect = {
      chart = {
        repository = "oci://registry.example.com/charts"
        version    = "0.1.0-test"
        cluster_agent_image = {
          repository = "registry.example.com/castai/omni-cluster-agent"
          tag        = "0.1.0-test"
        }
        node_agent_image = {
          repository = "registry.example.com/castai/omni-node-agent"
          tag        = "0.1.0-test"
        }
      }
      helm_values = {
        controlPlane = {
          logLevel = "debug"
        }
      }
    }
  }

  assert {
    condition     = strcontains(kubernetes_config_map_v1.helm_values[0].data["omni-connect-overrides.yaml"], "debug")
    error_message = "GitOps must export the user-provided Helm overrides instead of dropping them"
  }

  assert {
    condition     = !contains(keys(kubernetes_config_map_v1.helm_values[0].data), "postgres")
    error_message = "Overriding one control-plane field must not change unrelated defaults"
  }
}

run "enabled_custom_service" {
  command = plan

  variables {
    install_omni_connect = true
    omni_connect = {
      chart = {
        repository = "oci://registry.example.com/charts"
        version    = "0.1.0-test"
        cluster_agent_image = {
          repository = "registry.example.com/castai/omni-cluster-agent"
          tag        = "0.1.0-test"
        }
        node_agent_image = {
          repository = "registry.example.com/castai/omni-node-agent"
          tag        = "0.1.0-test"
        }
      }
      service = {
        type = "NodePort"
        annotations = {
          "service.beta.kubernetes.io/aws-load-balancer-scheme" = "internal"
        }
      }
    }
  }

  assert {
    condition     = module.omni_connect[0].helm_values.controlPlane.service.type == "NodePort"
    error_message = "The configured control-plane service type must be honored"
  }

  assert {
    condition     = module.omni_connect[0].helm_values.controlPlane.service.annotations["service.beta.kubernetes.io/aws-load-balancer-scheme"] == "internal"
    error_message = "Service annotations must be propagated for internal load balancers"
  }
}

run "enabled_eks_role_only" {
  command = plan

  variables {
    install_omni_connect = true
    omni_connect = {
      chart = {
        repository = "oci://registry.example.com/charts"
        version    = "0.1.0-test"
        cluster_agent_image = {
          repository = "registry.example.com/castai/omni-cluster-agent"
          tag        = "0.1.0-test"
        }
        node_agent_image = {
          repository = "registry.example.com/castai/omni-node-agent"
          tag        = "0.1.0-test"
        }
      }
      kubelet_aws = {
        node_role_arn = "arn:iam:role/omni-edge-test"
      }
    }
  }

  assert {
    condition     = !contains(keys(module.omni_connect[0].helm_values.omninet.kubeletAWS), "clusterName") && !contains(keys(module.omni_connect[0].helm_values.omninet.kubeletAWS), "usernamePrefix")
    error_message = "Optional kubelet_aws fields must not be emitted as empty strings"
  }
}
