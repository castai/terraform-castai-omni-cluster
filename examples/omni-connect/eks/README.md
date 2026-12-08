# omni-connect EKS demo

Creates a greenfield EKS cluster, onboards it to CAST AI with autoscaling, installs
**omni-connect** (NATIVE / virtual-node), registers a native AWS edge location + node
template, and SSH-joins a manual edge VM in another region.

## Prerequisites

- `terraform` >= 1.9
- `aws` authenticated (`aws sso login` or credentials)
- `kubectl`, `ssh`, `curl`, and `helm` on your PATH
- A CAST AI API token with permission to onboard clusters and manage autoscaling
- A default VPC in the edge region for the manually joined VM
- For CI charts in Artifact Registry: `gcloud` auth + `helm registry login` to
  `us-central1-docker.pkg.dev`

## Run

Copy or edit `terraform.tfvars` (gitignored). Required at minimum:

```hcl
cluster_name     = "my-demo"
castai_api_token = "<cast-ai-api-token>"

# Optional: pin omni-connect chart / images (defaults live in versions.tf)
# chart_version  = "0.0.0-ci.412cc831"
# image_tag      = "0.0.0-ci.412cc831"
# registry       = "us-central1-docker.pkg.dev/cicd-master-oxk5/helm-charts-public"
# image_registry = "ghcr.io/castai/images"
```

Then:

```sh
terraform init
terraform apply
```

Use a unique `cluster_name` if you share the AWS account (IAM roles, EKS, S3, etc.
are named from it). Optional: `castai_api_url` for non-prod CAST AI.

Apply takes roughly 20–30 minutes (mostly EKS + node group). Watch for
`running the join command on the edge VM...` when the manual edge joins.

Kubeconfig is written to `.kubeconfig` in this directory. You can also:

```sh
aws eks update-kubeconfig --name <cluster_name> --region <region>
# or
export KUBECONFIG="$(pwd)/.kubeconfig"
```

## Inspect

### Nodes

After apply you typically have the EKS workers plus the manual edge node (other region):

```sh
kubectl get nodes -o wide
```

### Omni-connect pods

Self-hosted omni-connect needs cluster-agent, control plane, node-agent, and postgres.
Namespace is **`castai-agent`** (same namespace CAST AI onboarding uses):

```sh
kubectl get pods -n castai-agent -o wide
```

Expect `omni-cluster-agent`, `omni-controlplane`, `omni-gateway-*`, `omni-node-agent-*`,
`omni-postgres-0`, etc. Control-plane and gateway Services should get EXTERNAL-IPs
(NLB via AWS Load Balancer Controller).

### CAST AI autoscaling

The example creates a default EKS node configuration and an `omni-connect-edge` node
template targeting the native edge location in `var.edge_region`.

The native edge location gets its own private subnets and NAT. The manual edge VM stays
in the default VPC, uses the SSH `JoinRequest` flow, and is not autoscaled; CAST AI
provisions additional native edges via the node template when matching workloads pend.

Useful outputs: `castai_cluster_id`, `edge_location_id`, `edge_location_name`,
`edge_node_template_name`.

## DRA / MIG

Optional. Prepare NVIDIA DRA / MIG on **main-cluster** GPU nodes and NATIVE Omni edges
(virtual-node mode). Install runs on the main EKS cluster — **no** edge-location GPU
addons.

1. With the cluster up and kubeconfig set (K8s ≥ 1.34):

   ```bash
   export KUBECONFIG="$(pwd)/.kubeconfig"
   ./install-nvidia-gpu.sh
   ```

   This installs:
   - **GPU Operator** ([`gpu-operator-values.yaml`](./gpu-operator-values.yaml)) — MIG Manager
     on Omni edge GPUs (NFD + operands tolerate Cast/Omni edge taints; host driver used,
     classic device plugin **disabled**). Does **not** use Operator `GPUCluster` managed DRA.
   - **Standalone DRA driver** (`nvidia-dra-driver-gpu` in namespace `nvidia`, values in
     [`dra-nvidia-values.yaml`](./dra-nvidia-values.yaml)) — controller runs immediately so
     Cast AI can detect DRA; kubelet plugin targets `nvidia.com/gpu.dra=true` (+ edge
     tolerations). Do **not** select on `nvidia.com/gpu.present=true`: Cast often sets
     `present=false` on DRA nodes (classic device-plugin path off) even when GPUs exist.

   Confirm Cast can see DRA:

   ```bash
   kubectl get pods -n nvidia
   # expect nvidia-dra-driver-gpu-controller-* Running
   ```

2. Terraform already defines (`dra.tf` / `castai.tf`):
   - `dra-gpu` Bottlerocket node configuration
   - `dra-in-region` — main-cluster GPU template (`g5`/`g6`/`g7`/`g7e`/`p4d`/`p5*`)
   - `dra-edge` — US NATIVE edge (`var.edge_region`, default `us-west-2`)
   - `dra-edge-mig` — Europe NATIVE edge (`var.edge_mig_region`, default `eu-central-1`)
     for MIG-capable families (`g7`/`g7e`/`p4d`/`p5*`)

3. Deploy a sample claim/workload when ready:

   ```bash
   # In-region (node template dra-in-region)
   kubectl apply -f draworkload.yaml
   kubectl -n gpu-test1-dra get pods -w

   # US NATIVE edge (dra-edge): set omni.cast.ai/edge-location-id first
   # terraform output -raw edge_location_id
   kubectl apply -f draworkload-edge.yaml
   kubectl -n gpu-test1-dra-edge get pods -w

   # Europe MIG edge (dra-edge-mig):
   # terraform output -raw edge_mig_location_id
   # sed "s/<ADD EDGE_MIG_LOCATION_ID>/$(terraform output -raw edge_mig_location_id)/" \
   #   draworkload-edge-mig.yaml | kubectl apply -f -
   kubectl -n gpu-test1-dra-edge-mig get pods -w
   ```

## Teardown

```sh
terraform destroy
```

`JoinRequest` is single-use: if the edge VM reboots and the join command is stale,
re-run:

```sh
terraform apply -target=module.edge_join
```

## Notes

- Omninet overlay is `100.127.0.0/16`. It is not routed in the VPC; gateways masquerade
  edge-bound traffic.
- In virtual-node mode the edge kubelet joins with the forwarding pod IP as its node IP.
- Public subnets are tagged for AWS LB Controller (`kubernetes.io/role/elb` + cluster
  shared tag) so the control-plane NLB can provision.
- Chart values for the public control-plane Service live under
  `controlPlane.service.public` (annotations include NLB scheme/type/target-type).
