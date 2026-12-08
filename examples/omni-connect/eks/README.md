# omni-connect EKS demo

Greenfield EKS + CAST AI autoscaling + **omni-connect** (NATIVE / virtual-node), with
optional NVIDIA **DRA** GPU workloads in three placements:

| # | What | Node template | Workload manifest |
|---|------|---------------|-------------------|
| 1 | DRA whole GPU **or** MIG in the **main EKS region** | `dra-main-region` | `draworkload-main-region.yaml` |
| 2 | DRA whole GPU **or** MIG on the **US native edge** | `dra-us-edge` | `draworkload-us-edge.yaml` |
| 3 | DRA **MIG-only** on the **EU native edge** (RTX) | `dra-eu-edge-mig` | `draworkload-eu-edge-mig.yaml` |

Terraform also registers a non-GPU `omni-connect-edge` template and can SSH-join a
manual edge VM in another region (separate from the DRA GPU paths above).

---

## Prerequisites

- `terraform` >= 1.9
- `aws` authenticated (`aws sso login` or credentials / `AWS_PROFILE`)
- `kubectl`, `ssh`, `curl`, and `helm` on your PATH
- A CAST AI API token that can onboard clusters and manage autoscaling
- A default VPC in the edge region for the manually joined VM
- For CI charts in Artifact Registry: `gcloud` auth + `helm registry login` to
  `us-central1-docker.pkg.dev`
- Kubernetes **≥ 1.34** on the EKS cluster (required for DRA)

---

## Step 1 — Configure and apply Terraform

Edit `terraform.tfvars` (gitignored). Minimum:

```hcl
cluster_name     = "my-demo"
castai_api_token = "<cast-ai-api-token>"
```

Optional pins (defaults in `versions.tf`):

```hcl
# chart_version  = "0.0.0-ci...."
# image_tag      = "0.0.0-ci...."
# registry       = "us-central1-docker.pkg.dev/cicd-master-oxk5/helm-charts-public"
# image_registry = "ghcr.io/castai/images"
```

```sh
terraform init
terraform apply
```

**Watch out**

- Use a unique `cluster_name` if the AWS account is shared (IAM, EKS, S3 names derive from it).
- Apply is ~20–30 minutes (EKS + node group). Look for `running the join command on the edge VM...` when the manual edge joins.
- Terraform already creates the DRA node configuration (`dra-gpu`) and the three templates in the table above, plus the EU edge location used for MIG GPU DRA.

**Kubeconfig**

```sh
export KUBECONFIG="$(pwd)/.kubeconfig"
# or
aws eks update-kubeconfig --name <cluster_name> --region <region>
```

Useful outputs later:

```sh
terraform output castai_cluster_id
terraform output edge_location_id          # US edge (workload 2)
terraform output edge_mig_location_id      # EU MIG edge (workload 3)
terraform output dra_main_region_node_template_name
terraform output dra_us_edge_node_template_name
terraform output edge_mig_node_template_name
```

---

## Step 2 — Sanity-check the cluster

```sh
kubectl get nodes -o wide
kubectl get pods -n castai-agent -o wide
```

Expect `omni-cluster-agent`, `omni-controlplane`, `omni-gateway-*`, `omni-node-agent-*`,
`omni-postgres-0`. Control-plane / gateway Services should get EXTERNAL-IPs (NLB).

**Watch out**

- Omninet is `100.127.0.0/16` (not VPC-routed; gateways masquerade edge traffic).
- Native edge nodes use virtual-node mode; edge kubelet node IP is the forwarding pod IP.
- The manual joined edge VM is **not** autoscaled. Native GPU edges are provisioned by CAST
  when a matching DRA workload is pending.

---

## Step 3 — Install standalone NVIDIA DRA (required before GPU DRA workloads)

```sh
export KUBECONFIG="$(pwd)/.kubeconfig"
./install-nvidia-gpu.sh
```

This installs `nvidia-dra-driver-gpu` into namespace `nvidia` using
`dra-nvidia-values.yaml`, then applies `dra-deviceclasses.yaml`.

```sh
kubectl get pods -n nvidia
kubectl get deviceclass
kubectl get ds -n nvidia
```

Expect the **controller** Running. The **kubelet plugin** DaemonSet only schedules onto
nodes labeled `nvidia.com/gpu.dra=true` (it stays Desired=0 until CAST creates a DRA GPU node).

**Watch out**

- Install DRA **before** expecting CAST to treat the cluster as DRA-capable.
- Do **not** require `nvidia.com/gpu.present=true` on the kubelet plugin: CAST often sets
  `present=false` on DRA nodes even when GPUs exist (`dra-nvidia-values.yaml` overrides this).
- Clear **kubelet plugin** affinity that waits on `nvidia.com/mig.config.state=success`
  (GPU Operator mig-manager). This example relies on edge AMI cloud-init for MIG, not Operator;
  that default affinity leaves Desired=0 and ResourceClaims stuck in `pending` /
  `cannot allocate all claims`.
- Do not mix GPU Operator / `GPUCluster` managed DRA with this standalone install.

---

## Step 4 — Deploy a sample DRA workload

Pick one path. You can run more than one; each uses its own namespace.

### 1) Main region — whole GPU or MIG

Node template: `dra-main-region`  
Families: `g5` / `g6` / `g7` / `g7e` (spot allowed)

```sh
kubectl apply -f draworkload-main-region.yaml
kubectl -n dra-main-region get pods,resourceclaims -w
```

### 2) US native edge — whole GPU or MIG

Node template: `dra-us-edge`  
Families: `g5` / `g6` / `g7` / `g7e` (on-demand)  
The US edge does not force MIG partitions; MIG devices only appear if the instance
exposes them. The claim still accepts either whole GPU or MIG.

```sh
# Fill the placeholder from terraform output
sed "s/<ADD_US_EDGE_LOCATION_ID>/$(terraform output -raw edge_location_id)/" \
  draworkload-us-edge.yaml | kubectl apply -f -
kubectl -n dra-us-edge get pods,resourceclaims -w
```

### 3) EU native edge — MIG only (RTX)

Node template: `dra-eu-edge-mig`  
Families: `g7` / `g7e` only (on-demand)  
MIG is partitioned by the **edge AMI cloud-init** (no example `user_data` script). Typical RTX layouts:

- **g7** (RTX PRO 4500 32 GB) → `1g.16gb` × 2
- **g7e** (RTX PRO 6000 96 GB) → `1g.24gb` × 4

```sh
sed "s/<ADD_EU_EDGE_MIG_LOCATION_ID>/$(terraform output -raw edge_mig_location_id)/" \
  draworkload-eu-edge-mig.yaml | kubectl apply -f -
kubectl -n dra-eu-edge-mig get pods,resourceclaims -w
```

**Watch out — scheduling / claims**

- Edge manifests **must** set a real `omni.cast.ai/edge-location-id` (placeholders will never schedule).
- Edge pods need tolerations for `omni.cast.ai/edge` and
  `virtual-node.omni.cast.ai/not-allowed` (already in the sample YAMLs).
- Pending with `cannot allocate all claims` usually means no matching DRA **ResourceSlice**
  yet: kubelet plugin not on the node, MIG not created, or CEL selector mismatch.
- Confirm devices after a node is Ready:

  ```sh
  kubectl get resourceslice
  kubectl describe resourceclaim -n <namespace>
  ```

**Watch out — EU MIG**

- MIG comes from the edge AMI cloud-init. On a suspect node, confirm `cloud-init status`
  is `done` and `nvidia-smi -L` shows the expected MIG devices.
- To force CAST to provision a **new** EU MIG node while old matching nodes exist, cordon
  (or delete) those nodes first; otherwise the pending pod may bind to an existing Ready node.

**Watch out — autoscaler**

- First GPU node can take several minutes (quota, capacity, AMI, join, DRA plugin).
- Events may show `NodeCreationTriggered` from CAST before the node is Ready.
- Spot is enabled only on `dra-main-region`; edge GPU templates are on-demand on purpose.

---

## Teardown

```sh
terraform destroy
```

`JoinRequest` is single-use: if the manual edge VM reboots and the join command is stale:

```sh
terraform apply -target=module.edge_join
```

---

## Notes

- Public subnets are tagged for AWS LB Controller (`kubernetes.io/role/elb` + cluster
  shared tag) so the control-plane NLB can provision.
- Chart values for the public control-plane Service live under
  `controlPlane.service.public` (annotations include NLB scheme/type/target-type).
