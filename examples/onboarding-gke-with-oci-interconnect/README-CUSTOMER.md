# Customer guide: connect your GKE network to OCI

Run the `gcp/` stack in your own GCP project. It adds private connectivity
between your existing GKE network and the OCI operator's VCN using GCP
Partner Interconnect and OCI FastConnect.

Your GKE cluster must already be onboarded to CAST AI with Omni enabled.
The stack does not create a cluster, VPC, subnet, VM, or public endpoint.

## 1. Agree on the network inputs

Before applying, agree with the OCI operator on:

- the OCI VCN CIDR, which must not overlap your GKE node, pod, or service
  CIDRs;
- the interconnect region and bandwidth;
- MTU (the OCI example defaults to 1500);
- a secure channel for the pairing key and CAST AI credentials.

## 2. Configure and apply

You need Terraform >= 1.10, an authenticated GCP identity, Compute Engine
API access, and permission to read GKE and manage the relevant network
resources.

```sh
cd gcp
cp terraform.tfvars.example terraform.tfvars
```

Set the project, region, existing GKE cluster/network, OCI VCN CIDR, and
`gcp_firewall_target_tags`. The tags must identify the GKE nodes or
load-balancer backends that should receive Omni traffic. The stack checks
that the supplied VPC and subnet are the ones used by the GKE cluster.

```sh
terraform init
terraform plan
terraform apply
```

Three resources are created: a Cloud Router, one pre-activated PARTNER VLAN
attachment, and a firewall rule limited to TCP 8443/8132 and UDP 51840 from
the OCI VCN to the configured tags.

## 3. Share the handoff values

```sh
terraform output -raw gcp_pairing_key
terraform output -raw gcp_subnet_cidr
terraform output -json gke_pod_cidrs
terraform output -raw gke_service_cidr
```

Send these values through the agreed secure channel. The pairing key is
sensitive; do not paste it into tickets, committed files, or public chat.
No GCP credential is required by the OCI stack.

## 4. Verify

After the OCI operator applies its stack, check BGP:

```sh
gcloud compute routers get-status <router-name> \
  --region=<your-region> --project=<your-project>
```

Then verify the Omni internal load balancers and edge-node join with the
OCI operator. BGP alone is not sufficient validation.

## Teardown

Coordinate with the OCI operator so its virtual circuit and edge location
are removed first. Then run `terraform destroy` in `gcp/`. Only the router,
attachment, and firewall rule created by this stack are removed.

A single attachment is not highly available. Use a second attachment and
virtual circuit for production.
