# Private-path & WireGuard proof — GKE ↔ AWS Omni edge (`eu-central-1-peered`)

**Date:** 2026-12-14 (captures taken ~22:15 UTC)  
**Main cluster:** `gke-aws-vpn-omni` (GKE `europe-west3-a`)  
**Edge location:** `eu-central-1-peered` (`01a27680-a88c-7d77-8e85-96173893cf7f`), SHARED control plane, `vpc_peered = true`  
**EdgeCluster:** `castai-omni/eu-central-1-peered-3893cf7f` — `Ready=True`, `controlPlane.endpointAccess=Private`  
**Edge node:** `private-node-2` (`i-03f8631f3006be209`, `eu-central-1a`, private IP `10.20.3.133`, **no public IP**)

## Verdict

| Question | Answer | Section |
|---|---|---|
| Are the Omni endpoints (k0s API, Liqo WireGuard) private? | **Yes** — both are GCP Internal LBs (`10.10.0.3`, `10.10.0.4`) | [2](#2-omni-endpoints-are-internal-load-balancers) |
| Does the WireGuard tunnel run over the interconnected VPCs? | **Yes** — outer UDP is `10.20.3.133:20557` ⇄ `10.10.0.4:51840`, routed via the VGW / HA VPN | [4](#4-wireguard-outer-path-is-private) |
| Does main ↔ edge pod traffic stay private? | **Yes** — every tested path is RFC1918 end-to-end and crosses only the HA VPN | [6](#6-pod-to-pod-traffic) |
| Does all main ↔ edge pod traffic go through WireGuard? | **No** — edge → main traffic addressed to raw `10.11.0.0/16` pod IPs bypasses WireGuard and goes natively over the HA VPN (still private) | [6.3](#63-edge--main-real-main-pod-ip-native-vpn-no-wireguard) |

---

## Topology

```text
┌─ GCP europe-west3 · VPC 10.10.0.0/16 ────────────────────────────────┐
│ GKE node gke-…-6dnr                 10.10.0.2                        │
│   main-http pod                     10.11.0.78                       │
│   Liqo gateway pod (WireGuard)      10.11.0.76:51840/UDP             │
│ Internal LB (k0s API/konnectivity)  10.10.0.3:8443,8132/TCP          │
│ Internal LB (WireGuard)             10.10.0.4:51840/UDP → gw pod     │
│ Cloud Router advertises             10.10/16, 10.11/16, 10.12/16     │
└────────────────────────────────────────────────┬─────────────────────┘
                                                 │ Cloud HA VPN ⇄ AWS VGW
                                                 │ 2 IPsec tunnels UP, BGP established
                                                 │ WireGuard outer packets ride inside:
                                                 │ 10.20.3.133:20557 ⇄ 10.10.0.4:51840/UDP
┌─ AWS eu-central-1 · BYO VPC 10.20.0.0/16 ──────┴─────────────────────┐
│ private-node-2 (i-03f8631f3006be209) 10.20.3.133, no public IP       │
│   peered-edge-http pod               10.244.0.19                     │
│ Route table rtb-02f3aada1be0e92eb:                                   │
│   10.10/16, 10.11/16, 10.12/16       → vgw-0542706cd95340ba8 (VPN)   │
│   0.0.0.0/0                          → NAT (not used by WireGuard)   │
└──────────────────────────────────────────────────────────────────────┘
```

### CIDRs

| Network | CIDR |
|---|---|
| GCP nodes / GKE pods / GKE services | `10.10.0.0/16` / `10.11.0.0/16` / `10.12.0.0/16` |
| AWS BYO VPC (edge subnet `10.20.0.0/20`) | `10.20.0.0/16` |
| Edge pod CIDR (real) | `10.244.0.0/16` |

### How each side addresses the other (Liqo remapping)

| Workload | Real pod IP | Address used from main | Address used from edge |
|---|---|---|---|
| `main-http` | `10.11.0.78` | `10.11.0.78` | `10.8.0.78` (edge side translates `10.8.0.0/16` ↔ `10.11.0.0/16`) |
| `peered-edge-http` | `10.244.0.19` | `10.13.0.19` (main gateway translates `10.13.0.0/16` ↔ `10.244.0.0/16`) | `10.244.0.19` |

---

## 1. Configuration

`castai.tf` (module `castai_aws_edge_location`):

```hcl
module "castai_aws_edge_location" {
  source  = "castai/omni-edge-location-aws/castai"
  version = "~> 2.6"

  name               = var.edge_location_name          # eu-central-1-peered
  region             = var.aws_region                  # eu-central-1
  control_plane_mode = "SHARED"

  vpc_id     = aws_vpc.edge.id
  vpc_cidr   = var.aws_vpc_cidr                        # 10.20.0.0/16
  subnet_ids = aws_subnet.private[*].id
  vpc_peered = true
  # ...
}

resource "aws_security_group_rule" "edge_from_gcp" {
  security_group_id = module.castai_aws_edge_location.aws_resources.security_group_id
  type              = "ingress"
  protocol          = "-1"
  cidr_blocks       = [var.gcp_vpc_cidr, var.gcp_pods_cidr, var.gcp_services_cidr]
  # ...
}
```

`vpc_peered = true` makes omni-provisioner return `EndpointAccess=Private`. omni-agent then annotates the k0s and Liqo
gateway Services with `networking.gke.io/load-balancer-type: Internal`. The public docs saying `vpcPeered` is ignored
for non-EKS mains are outdated.

Resulting security group `sg-0029cd04509528e7a` (`castai-omni-eu-central-1-peered`): ingress all protocols from
`10.10.0.0/16`, `10.11.0.0/16`, `10.12.0.0/16`.

---

## 2. Omni endpoints are internal load balancers

```text
$ kubectl get svc -A | grep 3893cf7f
castai-omni                        kmc-eu-central-1-peered-3893cf7f-lb  LoadBalancer  10.12.181.208  10.10.0.3  8443/TCP,8132/TCP
omni-eu-central-1-peered-3893cf7f  gw-eu-central-1-peered-3893cf7f      LoadBalancer  10.12.255.137  10.10.0.4  51840/UDP
```

Both Services carry `networking.gke.io/load-balancer-type: Internal` (`externalTrafficPolicy: Local`).

GCP forwarding rules backing them:

```text
NAME                                                             IP_ADDRESS  IP_PROTOCOL  PORTS      LOAD_BALANCING_SCHEME
k8s2-tcp-w6cqg2p2-castai-om-kmc-eu-central-1-peered-38-42fa56h0  10.10.0.3   TCP          8443,8132  INTERNAL
k8s2-udp-w6cqg2p2-omni-eu-central-1-p-gw-eu-central-1--474182lp  10.10.0.4   UDP          51840      INTERNAL
```

Liqo objects in `omni-eu-central-1-peered-3893cf7f`:

```text
gatewayserver/eu-central-1-peered-3893cf7f   endpoint={"addresses":["10.10.0.4"],"port":51840,"protocol":"UDP"}  MTU 1340
connection/gw-eu-central-1-peered-3893cf7f   Type=Server  Status=Connected  Latency=3ms
```

EdgeCluster conditions: `Ready`, `ControlPlaneReady`, `NetworkingReady`, `PeeringConfigured`,
`TunneledCIDRsConfigured` — all `True`.

---

## 3. Interconnected VPCs (HA VPN) are private and up

### VPN tunnels

| Side | Tunnel | Peer | State |
|---|---|---|---|
| GCP | `gke-aws-vpn-to-aws-0` | `18.197.36.246` | ESTABLISHED |
| GCP | `gke-aws-vpn-to-aws-1` | `3.67.173.157` | ESTABLISHED |
| AWS | `vpn-039ce23091686a539` tunnel `18.197.36.246` | CGW `34.157.58.217` | UP, 3 BGP routes |
| AWS | `vpn-0ff9ba23aad5d7b89` tunnel `3.67.173.157` | CGW `34.157.190.86` | UP, 3 BGP routes |

The second tunnel of each AWS VPN connection (`18.194.169.143`, `63.190.6.125`) shows DOWN because the example only
configures one GCP tunnel per AWS connection.

### BGP routes

GCP Cloud Router `gke-aws-vpn-router`:

```text
peer=gke-aws-vpn-aws-peer0 state=Established peerIp=169.254.204.13  learned=1 advertised=[10.11.0.0/16, 10.12.0.0/16, 10.10.0.0/16]
peer=gke-aws-vpn-aws-peer1 state=Established peerIp=169.254.176.245 learned=1 advertised=[10.11.0.0/16, 10.10.0.0/16, 10.12.0.0/16]
best: 10.20.0.0/16 via gke-aws-vpn-to-aws-0
best: 10.20.0.0/16 via gke-aws-vpn-to-aws-1
```

AWS route table `rtb-02f3aada1be0e92eb` (edge subnet `subnet-0445ccf55550b8191`, `10.20.0.0/20`, `MapPublicIpOnLaunch=False`):

| Destination | Target | Origin |
|---|---|---|
| `10.20.0.0/16` | local | CreateRouteTable |
| `10.10.0.0/16` | `vgw-0542706cd95340ba8` | EnableVgwRoutePropagation |
| `10.11.0.0/16` | `vgw-0542706cd95340ba8` | EnableVgwRoutePropagation |
| `10.12.0.0/16` | `vgw-0542706cd95340ba8` | EnableVgwRoutePropagation |
| `0.0.0.0/0` | `nat-048448fc524c3dca6` | CreateRoute |

### Node ↔ node over private IPs

From the GKE node host network (`liqo-fabric-g4l9f`):

```text
$ ip route get 10.20.3.133
10.20.3.133 via 10.10.0.1 dev eth0  src 10.10.0.2

$ ping -c4 10.20.3.133
4 packets transmitted, 4 packets received, 0% packet loss
round-trip min/avg/max = 2.812/3.120/3.905 ms

$ traceroute -n 10.20.3.133
 1  *  *  *
 2  10.20.3.133  4.588 ms  3.590 ms  3.184 ms
```

Source `10.10.0.2` → destination `10.20.3.133`, both RFC1918, reached via the GCP VPC router that holds the BGP route
`10.20.0.0/16` → HA VPN.

---

## 4. WireGuard outer path is private

`wg show` in the main gateway pod `gw-eu-central-1-peered-3893cf7f-77c8497669-z2twj` (pod IP `10.11.0.76`):

```text
interface: liqo-tunnel
  listening port: 51840

peer: I1TBcf2wspgS88tpDtQOeG/Eo5j8v12k0MRbHEfMwyo=
  endpoint: 10.20.3.133:20557
  allowed ips: 0.0.0.0/0
  latest handshake: 1 minute, 48 seconds ago
  transfer: 97.15 KiB received, 94.44 KiB sent
```

Outer WireGuard packets captured on the gateway pod's `eth0` (`tcpdump -nni any 'udp port 51840'`):

```text
22:15:32.436030 eth0  In  IP 10.20.3.133.20557 > 10.11.0.76.51840: UDP, length 160
22:15:32.436253 eth0  Out IP 10.11.0.76.51840 > 10.20.3.133.20557: UDP, length 160
```

Why this can only be the VPN path:

1. The WireGuard peer endpoint `10.20.3.133` is exactly the EC2 private IP of `private-node-2`, which has
   `PublicIpAddress=null`. If the traffic went through the NAT gateway, the peer would show the NAT EIP.
2. The edge dials the Internal LB `10.10.0.4`. The only AWS route to `10.10.0.0/16` is `vgw-0542706cd95340ba8`
   (the Site-to-Site VPN). `0.0.0.0/0 → NAT` is never matched.
3. An `INTERNAL` GCP forwarding rule is reachable only from inside the VPC or via hybrid connectivity (the HA VPN).
4. The GKE LB uses `externalTrafficPolicy: Local`, so the gateway sees the true client IP `10.20.3.133` without SNAT.

**Verdict:** Liqo WireGuard runs entirely over the interconnected private networks (AWS VPC ⇄ HA VPN ⇄ GCP VPC).

---

## 5. Workloads

| Namespace | Labels | `NamespaceOffloading` |
|---|---|---|
| `vpn-proof-peered` | `omni.cast.ai/enable-scheduling=true` | `LocalAndRemote`, Ready |
| `vpn-proof-main` | `omni.cast.ai/enable-scheduling-local-only=true` | `Local`, Ready |

| Workload | Namespace | Node | Pod IP (as seen on main) | Service |
|---|---|---|---|---|
| `peered-edge-http` | `vpn-proof-peered` | `private-node-2` (virtual node, AWS) | `10.13.0.19` | `peered-edge-http` `10.12.167.163:8080` |
| `main-http` | `vpn-proof-main` | `gke-gke-aws-vpn-omni-default-pool-de68c46c-6dnr` | `10.11.0.78` | `main-http` `10.12.91.88:8080` |

Both run `python:3.12-alpine` with `python -m http.server 8080`. Edge pod placement:

```yaml
nodeSelector:
  liqo.io/type: virtual-node
  omni.cast.ai/edge-location-name: eu-central-1-peered
# added by the Omni webhook:
tolerations:
  - key: virtual-node.omni.cast.ai/not-allowed
    operator: Exists
    effect: NoExecute
```

Inside the edge pod: `eth0 10.244.0.19/24`, default route `via 10.244.0.1`.

---

## 6. Pod-to-pod traffic

All captures ran in the main gateway pod (`kubectl exec … -c gateway -- tcpdump -nni any 'udp port 51840 or icmp or tcp port 8080'`).
Interfaces: `liqo.bkfjcrg22h` = geneve to the GKE node, `liqo-tunnel` = WireGuard, `eth0` = gateway pod NIC (outer UDP).

| # | Direction | Target | Ping | HTTP | Path |
|---|---|---|---|---|---|
| 6.1 | main → edge | `10.13.0.19` (pod IP) | 3/3, avg 4.2 ms | 200 | WireGuard over HA VPN |
| 6.1 | main → edge | `peered-edge-http.vpn-proof-peered.svc.cluster.local` → `10.12.167.163` | — | 200 | WireGuard over HA VPN |
| 6.2 | edge → main | `10.8.0.78` (Liqo-remapped main pod) | 2/2, avg 4.3 ms | 200 | WireGuard over HA VPN |
| 6.3 | edge → main | `10.11.0.78` (real main pod IP) | 3/3, avg 4.1 ms | 200 | Native HA VPN, no WireGuard |

### 6.1 Main → edge (WireGuard)

`main-http` pings and curls `10.13.0.19`. Every inner packet is followed by an outer WireGuard packet to `10.20.3.133`:

```text
22:15:33.088569 liqo.bkfjcrg22h In  IP 10.11.0.78 > 10.13.0.19: ICMP echo request, id 49, seq 0      # from GKE node (geneve)
22:15:33.088608 liqo-tunnel     Out IP 10.11.0.78 > 10.244.0.19: ICMP echo request, id 49, seq 0     # DNAT 10.13→10.244, into WG
22:15:33.088736 eth0            Out IP 10.11.0.76.51840 > 10.20.3.133.20557: UDP, length 128          # outer: private, over VPN
22:15:33.092464 eth0            In  IP 10.20.3.133.20557 > 10.11.0.76.51840: UDP, length 128
22:15:33.092550 liqo-tunnel     In  IP 10.244.0.19 > 10.11.0.78: ICMP echo reply, id 49, seq 0
22:15:33.092571 liqo.bkfjcrg22h Out IP 10.13.0.19 > 10.11.0.78: ICMP echo reply, id 49, seq 0        # back to GKE node
...
22:15:35.098912 liqo.bkfjcrg22h In  IP 10.11.0.78.33686 > 10.13.0.19.8080: Flags [S]
22:15:35.098958 liqo-tunnel     Out IP 10.11.0.78.33686 > 10.244.0.19.8080: Flags [S]
22:15:35.099020 eth0            Out IP 10.11.0.76.51840 > 10.20.3.133.20557: UDP, length 96
22:15:35.102569 eth0            In  IP 10.20.3.133.20557 > 10.11.0.76.51840: UDP, length 96
22:15:35.102616 liqo-tunnel     In  IP 10.244.0.19.8080 > 10.11.0.78.33686: Flags [S.]
22:15:35.102639 liqo.bkfjcrg22h Out IP 10.13.0.19.8080 > 10.11.0.78.33686: Flags [S.]
```

Edge server access log (client as the edge sees it):

```text
10.8.0.78 - - [14/Dec/2026 22:15:35] "GET / HTTP/1.1" 200 -
10.8.0.78 - - [14/Dec/2026 22:16:07] "GET / HTTP/1.1" 200 -     # via Service DNS
```

### 6.2 Edge → main via Liqo-remapped IP (WireGuard)

`peered-edge-http` pings and curls `10.8.0.78` (exec through the virtual kubelet). The edge side translates the
destination to `10.11.0.78` before WireGuard; the main gateway translates the source `10.244.0.19` → `10.13.0.19`:

```text
22:17:52.424706 liqo-tunnel     In  IP 10.244.0.19 > 10.11.0.78: ICMP echo request, id 65, seq 0
22:17:52.424747 liqo.bkfjcrg22h Out IP 10.13.0.19 > 10.11.0.78: ICMP echo request, id 65, seq 0
22:17:52.424844 liqo.bkfjcrg22h In  IP 10.11.0.78 > 10.13.0.19: ICMP echo reply, id 65, seq 0
22:17:52.424859 liqo-tunnel     Out IP 10.11.0.78 > 10.244.0.19: ICMP echo reply, id 65, seq 0
22:17:52.424925 eth0            Out IP 10.11.0.76.51840 > 10.20.3.133.20557: UDP, length 128
...
22:17:53.429144 liqo-tunnel     In  IP 10.244.0.19.45096 > 10.11.0.78.8080: Flags [S]
22:17:53.429195 liqo.bkfjcrg22h Out IP 10.13.0.19.45096 > 10.11.0.78.8080: Flags [S]
22:17:53.429301 liqo.bkfjcrg22h In  IP 10.11.0.78.8080 > 10.13.0.19.45096: Flags [S.]
22:17:53.429315 liqo-tunnel     Out IP 10.11.0.78.8080 > 10.244.0.19.45096: Flags [S.]
22:17:53.429457 eth0            Out IP 10.11.0.76.51840 > 10.20.3.133.20557: UDP, length 96
22:17:53.432942 liqo-tunnel     In  IP 10.244.0.19.45096 > 10.11.0.78.8080: Flags [P.], length 90: HTTP: GET / HTTP/1.1
```

Main server access log:

```text
10.13.0.19 - - [14/Dec/2026 22:17:53] "GET / HTTP/1.1" 200 -
```

### 6.3 Edge → main, real main pod IP (native VPN, no WireGuard)

`peered-edge-http` pings and curls `10.11.0.78` directly. The request succeeds, but **no ICMP or TCP/8080 packets
appear on the main gateway** during a 25 s capture. The traffic takes a different path:

```text
$ traceroute -n 10.11.0.78        # from the edge pod
 1  10.244.0.1   0.005 ms          # edge node (pod gateway)
 2  *  *  *                        # AWS VGW / HA VPN (no ICMP TTL replies)
 3  10.10.0.2    3.699 ms          # GKE node
 4  10.11.0.78   3.721 ms          # main-http pod
```

Main server access log shows the **edge node's** private IP as the client:

```text
10.20.3.133 - - [14/Dec/2026 22:16:01] "GET / HTTP/1.1" 200 -
10.20.3.133 - - [14/Dec/2026 22:16:28] "GET / HTTP/1.1" 200 -
```

The edge node masquerades the pod (`10.244.0.19` → `10.20.3.133`) and sends the packet with its VPC route
`10.11.0.0/16 → vgw-0542706cd95340ba8`. GKE pod IPs are VPC-native, so the GCP VPC delivers it to the pod directly.

This path is **still private** (RFC1918 only, over the HA VPN), but it is **not encrypted by WireGuard** — only by the
IPsec VPN. It happens because `10.11.0.0/16` is advertised over BGP to AWS and the edge cluster addresses main pods
as `10.8.0.0/16`, so raw `10.11.0.0/16` destinations are not routed into Liqo on the edge. `edge_tunneled_cidrs` is
empty (`[]`, direct).

---

## 7. Summary

| Check | Result | Evidence |
|---|---|---|
| EdgeCluster Ready, `endpointAccess=Private` | **Pass** | All conditions `True` |
| Edge namespace offloaded | **Pass** | `vpn-proof-peered` → `LocalAndRemote`, Ready |
| Workload on AWS edge node | **Pass** | `peered-edge-http` on `private-node-2` |
| Workload on GKE main | **Pass** | `main-http` on GKE node, `10.11.0.78` |
| Edge instance has no public IP | **Pass** | `PublicIpAddress=null`, subnet `MapPublicIpOnLaunch=False` |
| k0s API LB internal | **Pass** | `10.10.0.3`, forwarding rule `INTERNAL` |
| WireGuard LB internal | **Pass** | `10.10.0.4`, forwarding rule `INTERNAL` |
| HA VPN up, BGP exchanging routes | **Pass** | 2 tunnels ESTABLISHED/UP, `10.20/16` learned, `10.10/11/12` advertised |
| Node ↔ node over VPN | **Pass** | `10.10.0.2` → `10.20.3.133`, 0% loss, ~3 ms |
| WireGuard outer over VPN | **Pass** | Peer `10.20.3.133:20557` ⇄ `10.10.0.4:51840`, AWS route `10.10/16 → VGW` |
| Main → edge pod (IP + Service DNS) | **Pass** | Inner + outer packets in capture, HTTP 200 |
| Edge → main pod via remapped IP `10.8.0.78` | **Pass** | Inner + outer packets in capture, HTTP 200 |
| Edge → main pod via real IP `10.11.0.78` | **Pass (private, not WireGuard)** | Client seen as `10.20.3.133`, traceroute via GKE node, nothing on gateway |

---

## 8. Reproduce

```bash
PROJECT="<gcp_project_id>"   # plus AWS credentials for eu-central-1
gcloud container clusters get-credentials gke-aws-vpn-omni --zone europe-west3-a --project $PROJECT
NS=omni-eu-central-1-peered-3893cf7f
GW=$(kubectl -n $NS get pod -l networking.liqo.io/component=gateway -o jsonpath='{.items[0].metadata.name}')
FAB=$(kubectl -n castai-omni get pod -l app.kubernetes.io/name=fabric -o jsonpath='{.items[0].metadata.name}')
MAIN=$(kubectl -n vpn-proof-main get pod -l app=main-http -o jsonpath='{.items[0].metadata.name}')
EDGE=$(kubectl -n vpn-proof-peered get pod -l app=peered-edge-http -o jsonpath='{.items[0].metadata.name}')

# Edge location + internal endpoints
kubectl -n castai-omni get edgecluster eu-central-1-peered-3893cf7f -o jsonpath='{.spec.controlPlane.endpointAccess}{"\n"}'
kubectl get svc -A | grep 3893cf7f
gcloud compute forwarding-rules list --project $PROJECT --regions europe-west3 \
  --format='table(name,IPAddress,IPProtocol,ports.list(),loadBalancingScheme)' | grep -E 'NAME|peered'
kubectl -n $NS get gatewayserver,connection

# WireGuard peer endpoint + outer/inner capture
kubectl -n $NS exec $GW -c wireguard -- wg show
kubectl -n $NS exec $GW -c gateway -- timeout 20 tcpdump -nni any 'udp port 51840 or icmp or tcp port 8080'

# VPN / routing
gcloud compute vpn-tunnels list --project $PROJECT --regions europe-west3
gcloud compute routers get-status gke-aws-vpn-router --project $PROJECT --region europe-west3
aws ec2 describe-instances --region eu-central-1 --instance-ids i-03f8631f3006be209 \
  --query 'Reservations[].Instances[].[PrivateIpAddress,PublicIpAddress,SubnetId]'
aws ec2 describe-route-tables --region eu-central-1 --route-table-ids rtb-02f3aada1be0e92eb \
  --query 'RouteTables[].Routes[].[DestinationCidrBlock,GatewayId,NatGatewayId]'
kubectl -n castai-omni exec $FAB -- sh -c 'ip route get 10.20.3.133; ping -c4 10.20.3.133'

# Pod traffic (run while the tcpdump above is active)
kubectl -n vpn-proof-main exec $MAIN -- sh -c 'ping -c3 10.13.0.19; wget -qO- http://10.13.0.19:8080/ | head -3'
kubectl -n vpn-proof-main exec $MAIN -- wget -qS -O /dev/null http://peered-edge-http.vpn-proof-peered.svc.cluster.local:8080/
kubectl -n vpn-proof-peered exec $EDGE -- sh -c 'ping -c2 10.8.0.78; wget -qS -O /dev/null http://10.8.0.78:8080/'   # WireGuard
kubectl -n vpn-proof-peered exec $EDGE -- sh -c 'ping -c3 10.11.0.78; traceroute -n 10.11.0.78'                    # native VPN
kubectl -n vpn-proof-main logs deploy/main-http --since=10m
kubectl -n vpn-proof-peered logs deploy/peered-edge-http --since=10m
```
