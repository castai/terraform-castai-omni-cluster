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
- `gke-gcloud-auth-plugin` on PATH — the Kubernetes/Helm providers authenticate through it (`gcloud components install gke-gcloud-auth-plugin`)
- Terraform `>= 1.10`

Required GCP APIs are enabled by this stack (`compute`, `container`, `iam`).

## Configure and apply

```sh
cp tf.vars.example terraform.tfvars
# edit: gcp_project_id, castai_api_token

terraform init
terraform apply
```

`terraform.tfvars` holds your CAST AI API token — **never commit it**. The example ships its own `.gitignore` covering `*.tfvars`, `*.tfstate*`, `.terraform/`, and `*.tfplan`.

Apply creates cloud networking, GKE, VPN tunnels, CAST AI onboarding, Omni, and the AWS edge location in one root module.

## CAST AI / Omni notes

- Registers the GKE cluster with `castai_gke_cluster`, then installs **`castai-agent`** and **`castai-cluster-controller`** (required to apply cluster actions such as creating the SHARED `EdgeCluster` CR).
- Main cluster uses the repo root module with `install_omni_connect = false` → **omni-agent** and `provisioning_mode = VIRTUALNODE`.
- Edge location uses `castai/omni-edge-location-aws` with `control_plane_mode = "SHARED"` and BYO `vpc_id` / `subnet_ids`.
- `vpc_peered = true` → omni-provisioner sets `EndpointAccess=Private`; on GKE, omni-agent annotates the k0s and Liqo gateway Services with `networking.gke.io/load-balancer-type=Internal`, so the control plane and WireGuard stay on private IPs reachable over the VPN.
- Public docs that say `vpcPeered` is ignored for non-EKS mains are outdated relative to current omni-provisioner / omni-agent behavior.
- Versions are pinned so the private-endpoint behavior can't silently drift: the edge module is pinned to `2.6.0` and the `castai-agent` (`0.167.3`) / `castai-cluster-controller` (`0.92.26`) charts are pinned in `castai.tf`. Bump deliberately and re-run the Verification checks.

Optional: set `edge_tunneled_cidrs` to force selected destinations through the main cluster instead of direct edge routing.

## VPN design

HA VPN requires a Cloud Router, so routes are exchanged with **BGP** (not classic static VPN routes):

- GCP advertises node, pod, and service CIDRs
- AWS advertises the edge VPC CIDR (VGW route propagation on the private route table)
- Two tunnels (one per HA VPN interface / AWS VPN connection)

Firewall (GCP) and a security-group rule (AWS, on the edge module SG) allow all traffic between the GCP CIDRs and the AWS VPC CIDR — intentionally broad for this PoC; see [Security notes](#security-notes).

## Security notes

This example optimizes for proving the private path, not for least privilege:

- **BGP advertises GKE pod and service CIDRs to AWS** (`vpn.tf`), and the GCP firewall + edge SG allow all protocols between the AWS VPC and the GCP ranges. Consequence: any workload in the AWS edge VPC (or any pod scheduled on the edge) can reach every GKE pod IP and ClusterIP directly over the VPN, bypassing the Liqo WireGuard tunnel and main-cluster network policies. This is what makes the "raw pod IP" traffic in [PRIVATE-PATH-PROOF.md](PRIVATE-PATH-PROOF.md) section 6.3 work.
- **Hardened variant**: advertise only `gcp_vpc_cidr` in `google_compute_router_peer.aws`, set `edge_tunneled_cidrs = [var.gcp_pods_cidr, var.gcp_services_cidr]` so edge→main traffic is forced through the WireGuard tunnel, and narrow the GCP firewall to the Omni LB ports only — UDP `51840` (WireGuard), TCP `8443`/`8132` (k0s API/konnectivity).
- **NAT**: one NAT gateway in AZ0 only. It carries image pulls and CAST AI API egress only — Omni/WireGuard traffic never uses it — but it is a single point of failure for egress and adds cross-AZ transfer for AZ1 nodes. Add one NAT gateway (and public subnet) per AZ for multi-AZ edge deployments.
- **Edge module SG**: the example appends an ingress rule to the SG owned by `castai/omni-edge-location-aws` (pinned to `2.6.0`, which manages only self-ingress on that SG and exposes no external-ingress input). Re-check the module source before bumping it.

## Verification

1. **Tunnels up**

   ```sh
   gcloud compute vpn-tunnels list --region=europe-west3
   aws ec2 describe-vpn-connections --region eu-central-1 \
     --query 'VpnConnections[].{Id:VpnConnectionId,Telemetry:VgwTelemetry}'
   ```

2. **BGP routes propagated** — confirm the GCP prefixes landed in the edge private route table before creating the edge location:

   ```sh
   aws ec2 describe-route-tables --region eu-central-1 \
     --filters Name=tag:Name,Values=<name_prefix>-edge-private \
     --query 'RouteTables[].Routes[].DestinationCidrBlock'
   # expect 10.10.0.0/16 (nodes), 10.11.0.0/16 (pods), 10.12.0.0/16 (services)
   ```

3. **Private reachability** — from a GKE pod, reach an address in the AWS private subnets (or the reverse once an edge node exists).

4. **Omni edge** — confirm the edge location is ready in CAST AI, then deploy a workload that schedules onto the `eu-central-1-peered` edge.

5. **kubectl**

   ```sh
   gcloud container clusters get-credentials <gke_cluster_name> \
     --zone europe-west3-a --project <gcp_project_id>
   ```

6. **Private endpoints stay private** — after the edge location is `Ready`, confirm omni-provisioner/omni-agent kept the Omni endpoints internal. These checks fail loudly if an upgrade ever flips `EndpointAccess` back to public:

   ```sh
   kubectl -n castai-omni get edgecluster -o name
   kubectl -n castai-omni get edgecluster <edge_name> -o jsonpath='{.spec.controlPlane.endpointAccess}'   # expect: Private
   kubectl -n castai-omni get svc | grep -E 'kmc-|gw-'    # EXTERNAL-IP must be a private 10.x address
   gcloud compute forwarding-rules list --project <gcp_project_id> \
     --regions europe-west3 --format='table(name,IPAddress,IPProtocol,ports.list(),loadBalancingScheme)' \
     --filter='loadBalancingScheme=INTERNAL'
   ```

## Destroy

```sh
terraform destroy
```

NAT gateways, VPN, and GKE incur cost while the stack exists; destroy when finished.
