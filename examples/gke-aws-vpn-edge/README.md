# GKE Frankfurt + AWS eu-central-1 VPN Edge

Greenfield example that:

1. Creates a **GKE** cluster in **Frankfurt** (`europe-west3`)
2. Onboards it to CAST AI and enables **Omni** (VIRTUALNODE / omni-agent)
3. Creates an **AWS VPC** in **`eu-central-1`**
4. Connects the two networks with **GCP HA VPN ↔ AWS Site-to-Site VPN** (BGP)
5. Registers the AWS VPC as a **SHARED** Omni edge location using **BYO networking** with `vpc_peered = true`, so the Omni control plane and Liqo WireGuard endpoints are internal load balancers reachable only over the VPN

This follows the same CAST AI pattern as the GKE→OCI interconnect PoC (BYO edge network + private L3), with VPN instead of Partner Interconnect / FastConnect.

```text
  GCP europe-west3                         AWS eu-central-1
  ┌─────────────────────┐                  ┌──────────────────────┐
  │ GKE (Omni main)     │   HA VPN/BGP     │ VPC (BYO for Omni)   │
  │ VPC 10.10.0.0/16    │◄────────────────►│ 10.20.0.0/16         │
  │ pods 10.11.0.0/16   │                  │ SHARED edge location │
  │ internal Omni LBs   │                  │ (vpc_peered = true)  │
  └─────────────────────┘                  └──────────────────────┘
```

See [PRIVATE-PATH-PROOF.md](PRIVATE-PATH-PROOF.md) for packet captures and routing evidence that control-plane, WireGuard, and pod traffic stay on the private networks.

## Regions

| Side | Cloud region | Notes |
|---|---|---|
| Main cluster | GCP `europe-west3` (zone `europe-west3-a`) | Frankfurt |
| Edge location | AWS `eu-central-1` | Frankfurt |

## Default CIDRs (must not overlap)

| Range | CIDR |
|---|---|
| GCP nodes / VPC | `10.10.0.0/16` |
| GKE pods | `10.11.0.0/16` |
| GKE services | `10.12.0.0/16` |
| GKE master (`/28`) | `172.16.0.0/28` |
| AWS edge VPC | `10.20.0.0/16` |

## Prerequisites

- GCP project with billing, and credentials for the Google provider (`gcloud auth application-default login` or a service account)
- AWS credentials for `eu-central-1`
- CAST AI API token
- Terraform `>= 1.10`

Required GCP APIs are enabled by this stack (`compute`, `container`, `iam`).

## Configure and apply

```sh
cp tf.vars.example terraform.tfvars
# edit: gcp_project_id, castai_api_token

terraform init
terraform apply
```

Apply creates cloud networking, GKE, VPN tunnels, CAST AI onboarding, Omni, and the AWS edge location in one root module.

## CAST AI / Omni notes

- Registers the GKE cluster with `castai_gke_cluster`, then installs **`castai-agent`** and **`castai-cluster-controller`** (required to apply cluster actions such as creating the SHARED `EdgeCluster` CR).
- Main cluster uses the repo root module with `install_omni_connect = false` → **omni-agent** and `provisioning_mode = VIRTUALNODE`.
- Edge location uses `castai/omni-edge-location-aws` with `control_plane_mode = "SHARED"` and BYO `vpc_id` / `subnet_ids`.
- `vpc_peered = true` → omni-provisioner sets `EndpointAccess=Private`; on GKE, omni-agent annotates the k0s and Liqo gateway Services with `networking.gke.io/load-balancer-type=Internal`, so the control plane and WireGuard stay on private IPs reachable over the VPN.
- Public docs that say `vpcPeered` is ignored for non-EKS mains are outdated relative to current omni-provisioner / omni-agent behavior.

Optional: set `edge_tunneled_cidrs` to force selected destinations through the main cluster instead of direct edge routing.

## VPN design

HA VPN requires a Cloud Router, so routes are exchanged with **BGP** (not classic static VPN routes):

- GCP advertises node, pod, and service CIDRs
- AWS advertises the edge VPC CIDR (VGW route propagation on the private route table)
- Two tunnels (one per HA VPN interface / AWS VPN connection)

Firewall (GCP) and a security-group rule (AWS, on the edge module SG) allow all traffic between the GCP CIDRs and the AWS VPC CIDR.

## Verification

1. **Tunnels up**

   ```sh
   gcloud compute vpn-tunnels list --region=europe-west3
   aws ec2 describe-vpn-connections --region eu-central-1 \
     --query 'VpnConnections[].{Id:VpnConnectionId,Telemetry:VgwTelemetry}'
   ```

2. **Private reachability** — from a GKE pod, reach an address in the AWS private subnets (or the reverse once an edge node exists).

3. **Omni edge** — confirm the edge location is ready in CAST AI, then deploy a workload that schedules onto the `eu-central-1-peered` edge.

4. **kubectl**

   ```sh
   gcloud container clusters get-credentials <gke_cluster_name> \
     --zone europe-west3-a --project <gcp_project_id>
   ```

## Destroy

```sh
terraform destroy
```

NAT gateways, VPN, and GKE incur cost while the stack exists; destroy when finished.
