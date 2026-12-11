# Omni-Connect EKS with AWS VPC peering

This example creates an EKS cluster, CAST AI autoscaling, Omni-Connect, and native AWS
edge locations. It configures one edge location by default. Every edge location uses
private connectivity through a peered VPC.

## Resources

Terraform creates:

- An EKS cluster and managed node group in private subnets, using `terraform-aws-modules/eks/aws`.
- VPC networking and NAT gateway through `terraform-aws-modules/vpc/aws`.
- Public subnets used only by the module-managed NAT gateway.
- CAST AI onboarding and autoscaling configuration.
- Omni-Connect with a private control-plane Service.
- The AWS EBS CSI addon for PostgreSQL volume provisioning using the built-in `gp2` class.
- A native AWS edge location and a shared node template.
- DRA GPU configuration and templates for the main region and US edge.
- An edge VPC with private subnets and a regional NAT gateway.
- A cross-region VPC peering connection, accepter, and return routes.
- Security-group rules for the EKS API, webhooks, and Geneve traffic.

The public Omni control-plane Service and gateway load balancers are disabled. EKS nodes remain
in private subnets with outbound access through NAT. The EKS API retains public access for
administration and also enables private access.

The reusable implementation is in `../modules/edge-region-aws`. Its `peered` input defaults
to `true`.

## Prerequisites

- Terraform >= 1.9
- AWS credentials with permissions for EKS, EC2, VPC, IAM, and ELB
- `kubectl`, `helm`, and `python3` on your PATH
- Kubernetes >= 1.34 for the DRA installation
- A CAST AI API token that can onboard clusters and manage autoscaling
- Access to the configured chart and image registries

## Configure

Create `terraform.tfvars` with at least:

```hcl
cluster_name     = "my-peering-demo"
castai_api_token = "<cast-ai-api-token>"
```

The EKS region defaults to `us-east-1`. The US edge provider uses `us-east-2`. Its inline
VPC CIDR is `10.60.0.0/16` in `main.tf`.

The EKS VPC uses `10.40.0.0/16`. Keep every edge CIDR distinct from the EKS CIDR and other
edge CIDRs.

```hcl
chart_version = "1.0.0-rc.2"
image_tag     = "v1.0.0-rc.2"
```

See `variables.tf` for registry and other options.

## Add more AWS edge regions

Terraform requires a statically defined provider for each AWS region. Provider aliases
cannot be selected dynamically with `for_each`.

Use these steps for each additional region:

1. Add a provider block to `main.tf`:

   ```hcl
   provider "aws" {
     alias  = "edge_eu_central_1"
     region = "eu-central-1"
   }
   ```

2. Copy `module.castai_edge_location_us_east_2` in `main.tf`.
3. Rename the copied module to `castai_edge_location_eu`.
4. Change its provider alias, name, description, zones, and CIDR.
5. Use `aws.edge_eu_central_1`, explicit EU zones, and `10.42.0.0/16`.
6. Add the new module to `local.edge_locations`:

   ```hcl
   edge_locations = {
     (data.aws_region.edge_us_east_2.region) = module.castai_edge_location_us_east_2
     "eu-central-1"                           = module.castai_edge_location_eu
   }
   ```

Each module requires explicit zones. Static names keep subnet counts known during planning.
The default US module uses only `us-east-2a`.

The shared Omni node template and spot-only DRA template automatically include every entry.
The `dra_us_edge` template remains specific to the default US edge.

## Apply

```sh
terraform init
terraform apply
```

## Verify

```sh
aws eks update-kubeconfig --name <cluster_name> --region <region>
kubectl get nodes
kubectl get pods -n castai-agent -o wide
```

Useful outputs:

```sh
terraform output castai_cluster_id
terraform output edge_node_template_name
terraform output dra_main_region_node_template_name
terraform output dra_us_edge_node_template_name
terraform output spot_only_main_and_edge_node_template_name
```

CAST AI provisions native edges when pending workloads match the edge node template.
This example does not create a workload or a directly joined edge VM.

## Install NVIDIA DRA

The example retains the standalone NVIDIA DRA installation for GPU workloads.
Terraform does not run the installation script or workload manifests. Run them manually:

```sh
./assets/install-nvidia-gpu.sh
kubectl get pods -n nvidia
kubectl get deviceclass
```

The script installs `nvidia-dra-driver-gpu`, applies the DeviceClasses, and checks the
result. It does not install GPU Operator. Sample DRA workloads are provided separately.

## Deploy sample DRA workloads

Main EKS region:

```sh
kubectl apply -f assets/draworkload-main-region.yaml
kubectl -n dra-main-region get pods -w
```

US native edge:

```sh
kubectl apply -f assets/draworkload-us-edge.yaml
kubectl -n dra-us-edge get pods -w
```

The manifest targets the edge location by name:

```yaml
nodeSelector:
  scheduling.cast.ai/node-template: "dra-us-edge"
  omni.cast.ai/edge-location-name: "us-east-2"
```

When you add more regions, copy this manifest and change `us-east-2` to their location names.

Spot-only placement across the main region and US edge:

```sh
kubectl apply -f assets/draworkload-spot-only-main-and-edge.yaml
kubectl -n dra-spot-only-main-and-edge get pods -w
```

The DRA templates allow `g5`, `g6`, `g7`, and `g7e` instances. The spot-only template
allows `g5` and `g6`. Edge templates use on-demand instances, except the spot-only
shared template.

## Teardown

```sh
terraform destroy
```

Before removing the AWS Load Balancer Controller, Terraform waits for all VPC load balancers
to disappear. The wait has a ten-minute timeout. Set `AWS_PROFILE` when your environment
requires it.
