# omni-connect EKS demo

## Prerequisites

- `terraform` >= 1.9
- `aws` authenticated (`aws sso login` or credentials)
- `kubectl`, `ssh`, `curl` and `helm` (for the controller chart) on your PATH
- A CAST AI API token with permission to onboard clusters and manage autoscaling
- A default VPC in the edge region for the manually joined VM

## Run

```sh
export TF_VAR_castai_api_token="<cast-ai-api-token>"

terraform init
terraform apply
```

Set `TF_VAR_castai_api_url` as well when using a non-production CAST AI API.
The apply creates the EKS cluster and its networking, onboards it to CAST AI
with autoscaling enabled, installs omni-connect, registers a native edge
location and its node template, and joins the manual edge VM (watch for
`running the join command on the edge VM...`). It takes roughly 20-30 minutes,
most of it the EKS cluster and nodegroup.

## Inspect

### Nodes

You should have 3 nodes in total. In this example `ip-172-31-194-10` is edge node from another region.
```
NAME                          STATUS   ROLES    AGE    VERSION               INTERNAL-IP   EXTERNAL-IP      OS-IMAGE                        KERNEL-VERSION                            CONTAINER-RUNTIME
ip-10-40-0-243.ec2.internal   Ready    <none>   100m   v1.36.5-eks-9adbfea   10.40.0.243   100.48.22.31     Amazon Linux 2023.12.20261118   6.18.62-127.179.amzn2023.x86_64 (amd64)   containerd://2.3.7+unknown
ip-10-40-1-29.ec2.internal    Ready    <none>   100m   v1.36.5-eks-9adbfea   10.40.1.29    13.218.192.112   Amazon Linux 2023.12.20261118   6.18.62-127.179.amzn2023.x86_64 (amd64)   containerd://2.3.7+unknown
ip-172-31-194-10              Ready    <none>   35m    v1.36.5               10.40.1.152   <none>           Ubuntu 24.04.5 LTS              7.0.0-1017-aws (amd64)                    containerd://2.2.1
```

### Omni-connect pods

Omni connect requires cluster-agent, omni-controlplane, omni-node-agent and omni-postgres components in self hosted setup.
In sass hosted setup omni-controlplane and omni-postgres are not needed.

```
kgp -n castai-omni
NAME                                          READY   STATUS    RESTARTS      AGE   IP            NODE                          NOMINATED NODE   READINESS GATES
omni-cluster-agent-5b5fbc9b69-g87p4           1/1     Running   0             40m   10.40.1.100   ip-10-40-1-29.ec2.internal    <none>           <none>
omni-controlplane-65d56bcffd-r6jvj            1/1     Running   0             40m   10.40.0.60    ip-10-40-0-243.ec2.internal   <none>           <none>
omni-controlplane-65d56bcffd-vgjcb            1/1     Running   0             40m   10.40.1.129   ip-10-40-1-29.ec2.internal    <none>           <none>
omni-edge-proxy-ip-172-31-194-10              1/1     Running   0             36m   10.40.1.152   ip-10-40-1-29.ec2.internal    <none>           <none>
omni-local-path-596887977d-8cvc8              1/1     Running   0             40m   10.40.1.251   ip-10-40-1-29.ec2.internal    <none>           <none>
omni-node-agent-ip-10-40-0-243.ec2.internal   1/1     Running   0             39m   10.40.0.243   ip-10-40-0-243.ec2.internal   <none>           <none>
omni-node-agent-ip-10-40-1-29.ec2.internal    1/1     Running   0             39m   10.40.1.29    ip-10-40-1-29.ec2.internal    <none>           <none>
omni-node-agent-ip-172-31-194-10              1/1     Running   0             33m   10.40.1.152   ip-172-31-194-10              <none>           <none>
omni-node-local-dns-9qn89                     1/1     Running   0             33m   10.40.1.152   ip-172-31-194-10              <none>           <none>
omni-postgres-0                               1/1     Running   0             40m   10.40.0.205   ip-10-40-0-243.ec2.internal   <none>           <none>
```

### Demo pods

Greeting-reader runs on edge nodes and can read s3 bucket content using EKS pod identity. Check it's logs to see it in action.

```
kgp -n omni-demo           
NAME                               READY   STATUS    RESTARTS   AGE   IP            NODE                         NOMINATED NODE   READINESS GATES
greeting-reader-7697cc86d7-svh2f   1/1     Running   0          13m   100.127.3.2   ip-172-31-194-10             <none>           <none>
greeting-writer-86bfdbc8b5-kfqz5   1/1     Running   0          13m   10.40.1.140   ip-10-40-1-29.ec2.internal   <none>           <none>
```

### CAST AI autoscaling

The example creates a default EKS node configuration for cloud nodes and an
`omni-connect-edge` node template. The template has on-demand autoscaling
enabled and explicitly references both the native edge location in
`var.edge_region` and its Ubuntu 24.04 edge configuration.

The native edge location uses its own private subnets and NAT in the edge
region, with the same Ubuntu AMI as the manual edge VM. The manual VM remains
in the default VPC, follows the original SSH join flow, and is not itself
autoscaled; CAST AI provisions additional native edge VMs through the node
template when matching unschedulable workloads require them.

Use the `castai_cluster_id`, `edge_location_id`, and
`edge_node_template_name` Terraform outputs to find the objects in CAST AI.

## DRA / MIG

Prepare the cluster for NVIDIA DRA / MIG workloads on **main-cluster** GPU nodes and on
NATIVE Omni edge nodes (virtual-node mode). GPU Operator (with managed DRA via
`GPUCluster`) is installed on the main EKS cluster — no edge-location GPU addons
are required for NATIVE.

1. Install NVIDIA GPU Operator with managed DRA (K8s ≥ 1.34.2):

   ```bash
   export KUBECONFIG="$(pwd)/.kubeconfig"
   ./install-nvidia-gpu.sh
   ```

   Follows the [Operator-managed driver + GPUCluster](https://docs.nvidia.com/datacenter/cloud-native/gpu-operator/latest/dra-intro-install.html#install)
   path (`v26.7.3`): `clusterPolicy.deployCR=false`, `gpuCluster.deployCR=true`,
   `driver.nvidiaDriverCRD.enabled=true`. ComputeDomains are disabled for this
   example. `daemonsets.tolerations` cover Cast AI GPU / Omni edge taints.
   Do not install a separate `dra-driver-nvidia-gpu` Helm release.

2. Apply Terraform so Cast AI has the shared `dra-gpu` node configuration plus two
   GPU node templates from `dra.tf`:
   - `dra-in-region` — main-cluster region only
   - `dra-edge` — same GPU constraints, allows provisioning in the NATIVE edge location

3. Deploy a sample claim/workload:

   ```bash
   # In-region (main cluster, node template dra-in-region)
   kubectl apply -f draworkload.yaml
   kubectl -n gpu-test1-dra get pods -w

   # EXPLICITLY target NATIVE edge provisioning (node template dra-edge)
   # modify the node selector first to reference the edge location id you just created
   # (terraform output -raw edge_location_id)
   kubectl apply -f draworkload-edge.yaml
   kubectl -n gpu-test1-dra-edge get pods -w
   ```

## Teardown

```sh
terraform destroy
```

The join request is single-use: if the edge VM reboots and the join command
is stale, re-run `terraform apply -target=module.edge_join`.

## Notes

- The omninet overlay is `100.127.0.0/16` (a slice of the shared address
  space) - the mesh the edges and gateways build between themselves.
  Nothing of it is routed in the VPC; the gateway masquerades edge-bound
  traffic instead.
- The edge kubelet joins with the forwarding pod's IP as its node IP. If
  the forwarding pod is ever rescheduled, the edge agent notices the new
  address through the netmap, re-issues the kubelet's serving certificate
  for it and restarts the kubelet - exec and logs recover on their own.
- NodePort and host-network services on the edge are not reachable
  through the node IP in this mode; pod-to-pod traffic is unaffected.
