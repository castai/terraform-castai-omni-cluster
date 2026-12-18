# GKE to OCI over Partner Interconnect and FastConnect

This advanced example connects an existing GKE cluster to a CAST AI Omni
edge location in OCI using private connectivity. It is intended for two
organizations with separate credentials and Terraform state:

- `gcp/`: the customer enables Omni on an existing CAST AI cluster using
  the standard Omni Agent and Liqo, then creates a Cloud Router, one Partner
  Interconnect VLAN attachment, and a scoped firewall rule on the GKE network.
- `oci/`: the OCI operator creates a private VCN/subnet, DRG, FastConnect
  virtual circuit, and the OCI Omni edge location on that same network.

The GKE cluster must already be registered in CAST AI; initial CAST AI
onboarding is not performed by this example. The GCP stack enables Omni and
explicitly sets `install_omni_connect = false`. It does not create a GKE
cluster, a GCP edge location, test VMs, or SSH access.

> **Not production-grade by itself:** one VLAN attachment and one virtual
> circuit provide no redundancy. For production, add a second attachment in
> another edge availability domain and a second FastConnect virtual circuit,
> then test failover and capacity.

## Architecture and ownership

```mermaid
flowchart TB
    subgraph GCP["Customer GCP project"]
        direction TB
        CASTAI["CAST AI Omni<br/>Omni Agent and Liqo"]
        GKE["Existing GKE cluster<br/>Internal Omni load balancers"]
        VPC["Existing VPC and subnet"]
        Router["Cloud Router"]
        Attachment["Partner Interconnect<br/>VLAN attachment"]
        CASTAI --> GKE --> VPC --> Router --> Attachment
    end

    subgraph OCI["OCI operator tenancy"]
        direction TB
        Circuit["FastConnect<br/>virtual circuit"]
        DRG["Dynamic Routing Gateway"]
        VCN["Private VCN and subnet"]
        Edge["CAST AI Omni<br/>edge location"]
        Circuit --> DRG --> VCN --> Edge
    end

    Attachment <-->|"Private interconnect<br/>BGP"| Circuit
```

`vcn_peered = true` tells Omni to use internal load balancers. It does not
create routes, BGP sessions, firewall rules, or the interconnect. The OCI
edge location references the same VCN and private subnet as FastConnect.

The OCI edge-location module v2.6.0 does not expose existing-network inputs
or `vcn_peered`, so this example uses `castai_edge_location` directly. When
the module supports those inputs, prefer it over duplicating its IAM setup.

## Prerequisites

- Terraform >= 1.10.
- An existing GKE cluster already registered in CAST AI, with its CAST AI
  organization and cluster IDs. Omni does not need to be enabled beforehand.
- GCP permissions to read GKE/network data and manage routers, VLAN
  attachments, and firewall rules; Compute Engine API enabled.
- Kubernetes permissions to create the CAST AI namespace, Secret, Helm
  releases, and Liqo/Omni resources in GKE.
- OCI permissions for VCN, DRG, FastConnect, NSGs, and IAM users/groups/
  policies/API keys in the selected compartment and tenancy home region.
- A CAST AI API token for both stacks, supplied through a protected
  environment or secret manager. Never put it in committed files or outputs.
- Agreed region pair, non-overlapping CIDRs, bandwidth, and MTU.

## Handoff contract

| Value            | Direction  | Purpose                                       |
| ---------------- | ---------- | --------------------------------------------- |
| OCI VCN CIDR     | OCI -> GCP | Source range for the scoped GCP firewall rule |
| GCP pairing key  | GCP -> OCI | FastConnect virtual circuit                   |
| GKE subnet CIDR  | GCP -> OCI | DRG route and scoped OCI egress               |
| GKE pod CIDRs    | GCP -> OCI | DRG routes and scoped OCI egress              |
| GKE service CIDR | GCP -> OCI | DRG route and scoped OCI egress               |

The pairing key is marked sensitive. Exchange it through an approved secure
channel. Do not exchange GCP/OCI credentials or commit Terraform state.

## 1. Enable Omni and apply the GCP stack

The customer runs this stack with their own GCP and CAST AI credentials. Set
the existing GKE cluster and network, CAST AI organization/cluster IDs, OCI
VCN CIDR, and explicit firewall target tags in `terraform.tfvars`.

```sh
cd gcp
cp terraform.tfvars.example terraform.tfvars
# Replace every placeholder, then authenticate to GCP and CAST AI.
export TF_VAR_castai_api_token='<token-from-your-secret-manager>'
terraform init
terraform plan
terraform apply
```

This single apply enables Omni through `castai_omni_cluster`, installs the
standard Omni Agent and Liqo in `castai-omni`, and creates the GCP
interconnect resources. It does not install Omni-Connect or create a GCP
edge location. The Cloud Router uses ASN 16550, which is required for
Partner Interconnect. Keep the standard CAST AI agents in `castai-agent`;
the two namespaces have separate purposes.

Provide `gcp_pairing_key`, `gcp_subnet_cidr`, `gke_pod_cidrs`, and
`gke_service_cidr` to the OCI operator. The pairing key requires
`terraform output -raw gcp_pairing_key` because it is sensitive.

## 2. Apply the OCI stack

```sh
cd ../oci
cp terraform.tfvars.example terraform.tfvars
# Set OCI, handoff, and CAST AI values.
export TF_VAR_castai_api_token='<token-from-your-secret-manager>'
terraform init
terraform plan
terraform apply
unset TF_VAR_castai_api_token
```

The OCI provider uses its standard SDK configuration. Configure both the
target region and the tenancy home region in `terraform.tfvars`.

## 3. Verify

1. Check the Omni Agent and Liqo workloads in GKE:

   ```sh
   kubectl get pods -n castai-omni
   kubectl get edgeclusters -n castai-omni
   ```

2. Check that the GCP attachment leaves `PENDING_PARTNER` and BGP is
   established:

   ```sh
   gcloud compute routers get-status <router-name> \
     --region=<gcp-region> --project=<gcp-project>
   ```

3. Check the OCI virtual circuit and DRG routes. Confirm that the GKE node,
   pod, and service CIDRs are routed through the DRG and that return routes
   exist on GCP.
4. Confirm that the GKE internal load balancers are reachable from OCI on
   TCP 8443/8132 and UDP 51840. The example firewall opens only these ports
   and only to the configured target tags.
5. In CAST AI, add the OCI edge location to a node template and verify that
   an edge node joins successfully. A BGP session or ping alone does not
   prove that Omni can join.

## Network notes

- The OCI subnet sets `prohibit_public_ip_on_vnic = true` and uses NAT for
  outbound bootstrap and image pulls. No public subnet is created.
- OCI NSG rules allow TCP 179 and UDP 5555 within the VCN, outbound TCP
  80/443, and the Omni control-plane/tunnel ports toward the GKE CIDRs.
  If your deployment uses IPIP instead of FOU, adjust the encapsulation rule.
- The default virtual-circuit MTU is 1500. Select 9000 only after verifying
  jumbo-frame support across the entire path, including the GCP VPC MTU.
- The GKE network and subnet inputs are checked against the cluster data.
  Pod CIDRs include additional node-pool ranges where available.
- Review your GKE network tags and internal load-balancer implementation:
  `gcp_firewall_target_tags` must match the actual destinations. Do not use
  an empty list or a tag shared by unrelated instances.

## Teardown

Coordinate both organizations. Remove edge nodes and the edge location from
node templates first, then destroy the OCI stack (including its virtual
circuit), and finally destroy the GCP stack. Do not delete the GKE cluster
or its existing VPC as part of this example.
