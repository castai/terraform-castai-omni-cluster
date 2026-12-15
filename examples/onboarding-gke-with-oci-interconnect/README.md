# GCP <-> OCI Interconnect - Two-Organization Setup

> **If you are the customer (GCP organization): start with
> [README-CUSTOMER.md](README-CUSTOMER.md)** — a focused step-by-step
> guide for your side only. This README is the full reference for both
> organizations.

Terraform + helper scripts for connecting a **GCP VPC** to an **OCI VCN**
over a private link (GCP Partner Interconnect <-> OCI FastConnect on
Google Cloud), in the two-organization scenario: each side is applied by
its own organization with its own credentials, and only plain values
cross the boundary — **no credentials are shared**.

- [gcp/](gcp/) — applied by the **GCP organization** on its *existing* VPC:
  Cloud Router, Partner Interconnect attachment, firewall rule for OCI
  ingress. No VPC, subnet, or VM is created.
- [oci/](oci/) — applied by the **OCI organization**: creates the **full
  network** (VCN, IGW, NAT gateway, a **private subnet** with
  `prohibit_public_ip_on_vnic = true` — required by CAST AI Omni — plus a
  **public subnet** for the test VM, dedicated route tables + security
  lists) plus the interconnect (DRG, DRG attachment, FastConnect virtual
  circuit). No VM is created.
- [scripts/](scripts/) — helper scripts for the test VMs:
  `setup-gcp.sh` creates a GCP-side VPC + subnet + test VM (only needed if
  the GCP org doesn't have a VPC yet); `setup-oci.sh` deploys the OCI test
  VM into the Terraform-created subnet. Cleanup counterparts included.

## The handoff contract

| Value | Direction | Needed for |
|---|---|---|
| **Pairing key** | GCP org -> OCI org | `gcp_pairing_key` variable of the OCI stack (virtual circuit) |
| GCP subnet CIDR | GCP org -> OCI org | `gcp_subnet_cidr` variable of the OCI stack (route table + security list) |
| OCI VCN CIDR | OCI org -> GCP org | `oci_vcn_cidr` variable of the GCP stack (firewall rule) |

No ASN needs to be shared: the GCP org picks its own Cloud Router ASN and
the OCI virtual circuit learns the peering from the pairing key itself.

## Order of operations

**GCP first, then OCI** — the OCI virtual circuit cannot be created without
the pairing key, while the GCP attachment waits in `PENDING_PARTNER` state
until the OCI side is provisioned.

```
1. Both orgs agree on: region pair, non-overlapping CIDRs
2. GCP org:  cd gcp && terraform apply
             -> send the `gcp_pairing_key` and `gcp_subnet_cidr` outputs
                to the OCI org
3. OCI org:  cd oci && terraform apply
             -> BGP establishes automatically within a few minutes
             -> send the `oci_vcn_cidr` output to the GCP org (if not
                already agreed in step 1)
4. Both orgs deploy test VMs (scripts/) and verify connectivity
```

## GCP side

### Prerequisites

1. **Terraform >= 1.5** and the **gcloud CLI** installed.
2. **Authentication** — Application Default Credentials:

   ```sh
   gcloud auth application-default login
   ```

   (or `GOOGLE_CREDENTIALS` pointing to a service account key JSON).
3. **IAM** — the identity running Terraform needs
   `roles/compute.networkAdmin` on the project.
4. **APIs** — the Compute Engine API enabled:

   ```sh
   gcloud services enable compute.googleapis.com --project=<your-project>
   ```
5. **An existing VPC + subnet** in a region that supports Partner
   Interconnect, with a CIDR that **does not overlap** the OCI VCN CIDR
   (there is no NAT in this design). If you don't have one,
   `scripts/setup-gcp.sh` creates a minimal VPC + subnet + test VM.
6. **Quota** for VLAN attachments in the chosen region (default quota is
   sufficient for a single attachment).

### Usage

```sh
cd gcp
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars: gcp_project, gcp_vpc_name, gcp_subnet_name, oci_vcn_cidr

terraform init
terraform apply

# share with the OCI org:
terraform output -raw gcp_pairing_key
terraform output -raw gcp_subnet_cidr
```

Check BGP status:

```sh
gcloud compute routers get-status <router-name> --region=<region> --project=<project>
```

## OCI side

### Prerequisites

1. **Terraform >= 1.5** and the **OCI CLI** installed and configured
   (`~/.oci/config` with a valid API key — see
   [OCI docs](https://docs.oracle.com/en-us/iaas/Content/API/Concepts/apisigningkey.htm)).
2. **IAM** — the identity running Terraform needs permissions to manage
   virtual-network-family in the compartment (VCN, DRG, FastConnect).
3. The **GCP pairing key** and **GCP subnet CIDR** from the GCP org.

### Usage

```sh
cd oci
cp terraform.tfvars.example terraform.tfvars
# edit terraform.tfvars: oci_compartment_id, oci_region, oci_vcn_cidr,
#                        gcp_pairing_key, gcp_subnet_cidr

terraform init
terraform apply

# share with the GCP org (if not already agreed):
terraform output -raw oci_vcn_cidr
```

## Trying it out (test VMs)

The scripts handle the test VMs (idempotent, safe to re-run). Edit the
variables at the top of each script first.

```sh
cd scripts

# GCP side (needs gcloud CLI authenticated) - only if you DON'T already
# have a VPC/subnet; creates VPC + subnet + IAP firewall rule + test VM:
./setup-gcp.sh

# OCI side (needs oci CLI configured) - deploys ONLY the test VM, into
# the subnet created by the OCI Terraform (run `terraform apply` in
# ../oci first; the subnet OCID is read from the Terraform output
# automatically, override with OCI_SUBNET_ID=... if needed):
./setup-oci.sh
```

Cleanup counterparts: `cleanup-gcp.sh` removes the GCP VPC + VM;
`cleanup-oci.sh` removes only the OCI test VM (the network is destroyed
with `terraform destroy` in ../oci).

## Important caveats

- **Single attachment = no redundancy.** This setup creates one VLAN
  attachment in one edge availability domain — fine for a PoC, **not
  production-grade**. For HA, create a second attachment on
  `AVAILABILITY_DOMAIN_2` (duplicate the
  `google_compute_interconnect_attachment` resource), share the second
  pairing key with the OCI org, and have them provision a second virtual
  circuit on their FastConnect. GCP's 99.99% SLA requires attachments in
  two edge availability domains.
- **`edge_availability_domain` spelling** (GCP side): keep the canonical
  API form `AVAILABILITY_DOMAIN_1`. Other spellings (e.g.
  `availability-domain-1`) make the provider force a replacement on every
  plan, generating a **new pairing key** each time.
- **Firewall scope**: the GCP rule allows **all protocols** from the whole
  OCI VCN CIDR — appropriate for a PoC. For production, scope it down
  (specific ports/protocols, or `target_tags` to limit which instances
  are reachable from OCI).
- **OCI subnets**: the VCN (default `10.0.2.0/24`) is split into a
  **private subnet** (`10.0.2.0/25`, `prohibit_public_ip_on_vnic = true` —
  required by CAST AI Omni provisioning and **immutable** in OCI) with
  outbound internet via a NAT gateway, and a **public subnet**
  (`10.0.2.128/25`) for the test VM with direct SSH via the IGW.
- **OCI routing/security**: both subnets use **dedicated** route table and
  security list resources instead of the VCN defaults, so the stack never
  replaces rules that might pre-exist on the VCN.
- **MTU**: for jumbo frames end-to-end, the GCP VPC should have MTU 8896
  and the OCI virtual circuit uses MTU 9000. If the GCP VPC has the
  default MTU 1500, either update it or set `ip_mtu = "MTU_1500"` on the
  OCI virtual circuit.
- **CIDR overlap**: the GCP subnet CIDR and OCI VCN CIDR must not
  overlap — there is no NAT in this design.
- **Teardown order**: destroy the OCI side first (or at least its virtual
  circuit), then the GCP side. Test VMs created by the scripts must be
  removed with the cleanup scripts (they are not in Terraform state).
