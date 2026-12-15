# Connecting Your GCP VPC to OCI — Customer Guide

This guide walks **you (the GCP organization)** through establishing a
private interconnect between your GCP VPC and our OCI VCN, using GCP
Partner Interconnect ↔ OCI FastConnect (Google Cloud).

**What you'll do:** run one small Terraform stack (~5 minutes) that adds a
Cloud Router, a VLAN attachment, and one firewall rule to your existing
VPC — then share two values with us. We handle everything on the OCI side.

**What this does NOT do:** it does not create or modify your VPC, subnets,
VMs, or any existing firewall rules. It does not give us any credentials
or access to your project — the only things you share with us are a
_pairing key_ and your _subnet CIDR_ (see "What gets shared" below).

---

## 1. Prerequisites

| Requirement                                            | How to check / set up                                               |
| ------------------------------------------------------ | ------------------------------------------------------------------- |
| Terraform >= 1.5                                       | `terraform version`                                                 |
| gcloud CLI, authenticated                              | `gcloud auth application-default login`                             |
| IAM role `roles/compute.networkAdmin` on the project   | ask your GCP admin                                                  |
| Compute Engine API enabled                             | `gcloud services enable compute.googleapis.com --project=<project>` |
| An existing VPC + subnet in the interconnect region    | you already have this                                               |
| Subnet CIDR that does **not** overlap our OCI VCN CIDR | we'll agree on CIDRs together before you start                      |

## 2. Fill in your values

```sh
cd gcp
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars`:

```hcl
gcp_project     = "your-gcp-project-id"
gcp_vpc_name    = "your-existing-vpc-name"
gcp_subnet_name = "your-existing-subnet-name"
oci_vcn_cidr    = "<CIDR we share with you>"   # e.g. 10.0.2.0/24
```

That's all — every other variable has a sensible default.

## 3. Apply

```sh
terraform init
terraform plan    # review: 3 resources to create, 0 to change/destroy
terraform apply
```

Expected result: **3 resources created** — a Cloud Router, a VLAN
attachment, and a firewall rule named `omnipoc-allow-oci-ingress`.

## 4. Share the outputs with us

```sh
terraform output -raw gcp_pairing_key
terraform output -raw gcp_subnet_cidr
```

Send us these two values.

Once we provision our side with the pairing key, **BGP establishes
automatically within a few minutes**. You can watch it happen:

```sh
gcloud compute routers get-status omnipoc-gcp-oci-router \
  --region=<your-region> --project=<your-project>
# look for: status: UP, bgpPeerState: Established
```

## 5. Verify connectivity

Once we confirm BGP is up, ping or curl any of our OCI test endpoints
from a VM in your VPC (we'll share private IPs):

```sh
ping -c 4 <oci-private-ip>
curl http://<oci-private-ip>
```

---

## What gets created in your project

| Resource        | Name (default)               | Purpose                                               |
| --------------- | ---------------------------- | ----------------------------------------------------- |
| Cloud Router    | `omnipoc-gcp-oci-router`     | BGP speaker for the interconnect                      |
| VLAN attachment | `omnipoc-gcp-oci-attachment` | the interconnect itself (PARTNER type, pre-activated) |
| Firewall rule   | `omnipoc-allow-oci-ingress`  | allows traffic from our OCI VCN CIDR into your VPC    |

Nothing else is touched. `terraform destroy` removes exactly these three
resources.

## Tearing down

When the PoC is over (coordinate with us first so we can remove our
virtual circuit):

```sh
cd gcp
terraform destroy
```

This removes the attachment, router, and firewall rule. Your VPC, subnet,
and VMs are untouched.
