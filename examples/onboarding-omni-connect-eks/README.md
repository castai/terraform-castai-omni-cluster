# Onboard an existing EKS cluster with omni-connect

This example performs **only cluster onboarding and omni-connect installation** on an existing EKS cluster. It does not create `EdgeLocation` resources, VMs, IAM roles, EKS access entries, GCP resources, or the legacy `omni-agent` runtime.

For backend-labelled join requests, the module supplies the configured API URL, organization and cluster IDs. By default, Omni-Connect reads the API token from the existing `castai-omni-agent-token` Secret through `castai.apiKeySecretRef`. The plaintext token is not included in the GitOps ConfigMap.

Set `omni_connect.use_api_key_secret_ref = false` to pass the token as `castai.apiKey` instead, without emitting `castai.apiKeySecretRef`. This uses the existing sensitive `castai_api_token` input, but the token is rendered into Helm values and, when `skip_helm = true`, into the GitOps ConfigMap. Protect the Terraform state and ConfigMap accordingly; the default Secret reference is recommended.

## Required inputs

| Input | Meaning |
|---|---|
| `eks_cluster_name` | Existing EKS cluster name |
| `eks_cluster_region` | AWS region of the cluster |
| Cast AI organization/cluster IDs | `organization_id` and `cluster_id` |
| `castai_api_token` | Sensitive CAST AI API token |
| `kubelet_node_role_arn` | **Required** purpose-built IAM role ARN for the external edge-kubelet identity |

The Node role and matching **EKS access entry are prerequisites managed by the user**. They are not the Cast AI cluster-onboarding role, a cloud VM-provisioning role, or the developer’s Tilt/WIF role.

## Ordinary variables

You do not need to populate `kubelet_aws` or write Helm values. The parent module derives the following defaults for EKS when `install_omni_connect = true`:

```text
kubeletAWS.clusterName = the EKS cluster name
kubeletAWS.nodeIdentity = true
kubeletAWS.servingSigner = beta.eks.amazonaws.com/app-serving
controlPlane.workloadIdentity.aws = true
```

Advanced fields under `omni_connect.kubelet_aws` remain available to override those defaults. For most users the only additional AWS-specific required input is `kubelet_node_role_arn`.

Configure chart artifacts and ordinary service/network settings through `omni_connect`:

```hcl
eks_cluster_name      = "<existing-eks-cluster>"
eks_cluster_region    = "us-east-1"
organization_id       = "<cast-ai-organization-id>"
cluster_id            = "<cast-ai-cluster-id>"
castai_api_token      = "<cast-ai-api-token>"
kubelet_node_role_arn = "<purpose-built-edge-node-role-arn>"

omni_connect = {
  chart = {
    repository = "oci://<chart-registry>"
    version    = "<chart-version>"
    cluster_agent_image = {
      repository = "<registry>/omni-cluster-agent"
      tag        = "<compatible-tag>"
    }
    node_agent_image = {
      repository = "<registry>/omni-node-agent"
      tag        = "<compatible-tag>"
    }
  }
  public_url = "https://omni.example.com"
}
```

`castai_api_token` is sensitive. Do not commit it to source control or print it. `namespace` defaults to `castai-agent`; use an appropriate namespace for the target cluster and ensure it exists for this root-module installation. The built-in EKS defaults for storage and load-balancing are used unless explicitly overridden. If `castai-agent` already exists, decide its ownership/import requirements explicitly: this root module also creates the namespace and must not silently take over an existing one.

Run:

```sh
terraform init
terraform plan
```

Review the plan before any apply. This example requires `castai/castai >= 9.24.0, < 10.0.0`. Set `skip_helm = true` for GitOps instead of directly managing a Helm release; the same AWS settings are computed into the exported Kubernetes ConfigMap.

## Verification

Check the control plane, PostgreSQL, agent health and backend-labelled join callbacks. Do not equate an applied plan, `Edge READY`, or a running VM with a real registered Kubernetes Node and functioning pod networking. Validate node identity, registration, heartbeat and application connectivity separately.
