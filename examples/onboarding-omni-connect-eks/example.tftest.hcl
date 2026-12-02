mock_provider "aws" {
  mock_data "aws_eks_cluster" {
    defaults = {
      endpoint = "https://cluster.example.com"
      certificate_authority = [{
        data = "dGVzdA=="
      }]
      kubernetes_network_config = [{
        service_ipv4_cidr = "172.20.0.0/16"
      }]
      vpc_config = [{
        vpc_id = "vpc-test"
      }]
    }
  }

  mock_data "aws_vpc" {
    defaults = {
      cidr_block_associations = [{
        cidr_block = "10.0.0.0/16"
        state      = "associated"
      }]
    }
  }
}

mock_provider "castai" {}
mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "external" {}
mock_provider "null" {}

variables {
  eks_cluster_name      = "test-cluster"
  eks_cluster_region    = "us-east-1"
  castai_api_token      = "test-only-token"
  organization_id       = "org-test"
  cluster_id            = "cluster-test"
  kubelet_node_role_arn = "arn:iam:role/omni-edge-test"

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
  }
}

run "root_module_defaults" {
  command = plan

  assert {
    condition     = module.castai_omni_cluster.omni_connect_enabled
    error_message = "The example must enable Omni-Connect"
  }

  assert {
    condition     = module.castai_omni_cluster.omni_connect_release.name == "castai-omni-connect"
    error_message = "The example must install the Omni-Connect Helm release by default"
  }
}

run "advanced_root_module_options" {
  command = plan

  variables {
    skip_helm = true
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
      use_api_key_secret_ref = false
      kubelet_aws = {
        username_prefix = "system:node:"
        rbac_group      = "system:nodes"
      }
      helm_values = {
        controlPlane = {
          logLevel = "debug"
        }
      }
    }
  }

  assert {
    condition     = module.castai_omni_cluster.omni_connect_release == null
    error_message = "The example must support the root module's GitOps mode"
  }
}
