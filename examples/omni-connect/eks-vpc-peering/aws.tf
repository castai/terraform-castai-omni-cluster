locals {
  service_cidr         = "10.96.0.0/16"
  vpc_cidr             = "10.40.0.0/16"
  private_subnet_cidrs = [for index in range(3) : "10.40.${index}.0/24"]
  public_subnet_cidrs  = [for index in range(3) : "10.40.${index + 100}.0/24"]
}

data "aws_availability_zones" "available" {
  state = "available"
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.0"

  name = "${var.cluster_name}-vpc"
  cidr = local.vpc_cidr

  azs                = slice(data.aws_availability_zones.available.names, 0, 3)
  private_subnets    = local.private_subnet_cidrs
  public_subnets     = local.public_subnet_cidrs
  enable_nat_gateway = true
  single_nat_gateway = true
  create_igw         = true

  private_subnet_tags = {
    "kubernetes.io/role/internal-elb"           = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  }
}

module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 21.0"

  name                    = var.cluster_name
  kubernetes_version      = var.cluster_version
  service_ipv4_cidr       = local.service_cidr
  endpoint_public_access  = true
  endpoint_private_access = true

  enable_cluster_creator_admin_permissions = true
  enable_irsa                              = true

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnets

  addons = {
    aws-ebs-csi-driver = {
      most_recent              = true
      service_account_role_arn = module.ebs_csi_irsa_role.iam_role_arn
    }
    coredns = {
      before_compute = true
    }
    kube-proxy = {}
    vpc-cni = {
      most_recent    = true
      before_compute = true
    }
  }

  eks_managed_node_groups = {
    main = {
      name           = "workers"
      instance_types = [var.node_instance_type]
      disk_size      = 100
      min_size       = var.cluster_nodes
      max_size       = var.cluster_nodes
      desired_size   = var.cluster_nodes
    }
  }
}

resource "aws_vpc_security_group_ingress_rule" "node_geneve" {
  security_group_id            = module.eks.node_security_group_id
  referenced_security_group_id = module.eks.node_security_group_id
  description                  = "Geneve between cloud nodes"
  ip_protocol                  = "udp"
  from_port                    = 6081
  to_port                      = 6081
}

resource "aws_iam_role" "edge" {
  name = "${var.cluster_name}-edge"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = module.eks.oidc_provider_arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${module.eks.oidc_provider}:sub" = "system:serviceaccount:${local.ns}:omni-edge-bootstrap"
        }
      }
    }]
  })
}

resource "time_sleep" "edge_role_propagation" {
  depends_on      = [aws_iam_role.edge]
  create_duration = "30s"
}

resource "aws_eks_access_entry" "edge" {
  cluster_name  = module.eks.cluster_name
  principal_arn = aws_iam_role.edge.arn
  type          = "EC2"

  depends_on = [time_sleep.edge_role_propagation]
}

module "ebs_csi_irsa_role" {
  source  = "terraform-aws-modules/iam/aws//modules/iam-role-for-service-accounts-eks"
  version = "~> 5.0"

  role_name             = "${var.cluster_name}-ebs-csi"
  attach_ebs_csi_policy = true

  oidc_providers = {
    main = {
      provider_arn               = module.eks.oidc_provider_arn
      namespace_service_accounts = ["kube-system:ebs-csi-controller-sa"]
    }
  }
}

resource "aws_iam_role" "lbc" {
  name = "${var.cluster_name}-lbc"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = module.eks.oidc_provider_arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${module.eks.oidc_provider}:sub" = "system:serviceaccount:kube-system:aws-load-balancer-controller"
        }
      }
    }]
  })
}

# Pinned upstream policy:
# https://github.com/kubernetes-sigs/aws-load-balancer-controller/blob/v3.6.3/docs/install/iam_policy.json
resource "aws_iam_role_policy" "lbc" {
  name = "aws-load-balancer-controller"
  role = aws_iam_role.lbc.id

  policy = file("${path.module}/assets/aws-lbc-policy.json")
}

resource "helm_release" "lbc" {
  name       = "aws-load-balancer-controller"
  namespace  = "kube-system"
  repository = "https://aws.github.io/eks-charts"
  chart      = "aws-load-balancer-controller"
  version    = "1.13.2"

  set = [
    {
      name  = "clusterName"
      value = module.eks.cluster_name
    },
    {
      name  = "region"
      value = var.region
    },
    {
      name  = "vpcId"
      value = module.vpc.vpc_id
    },
    {
      name  = "serviceAccount.create"
      value = "true"
    },
    {
      name  = "serviceAccount.name"
      value = "aws-load-balancer-controller"
    },
    {
      name  = "serviceAccount.annotations.eks\\.amazonaws\\.com/role-arn"
      value = aws_iam_role.lbc.arn
    },
  ]

  # Omni is destroyed before LBC because helm_release.omni depends on this release.
  # Give the controller time to remove its cloud load balancers before deleting it.
  provisioner "local-exec" {
    when = destroy

    command = <<-EOT
      set -e
      for attempt in $(seq 1 60); do
        remaining=$(aws elbv2 describe-load-balancers \
          --region "${self.set[1].value}" \
          --query "length(LoadBalancers[?VpcId==\`${self.set[2].value}\`].LoadBalancerArn)" \
          --output text)
        if [ "$remaining" = "0" ]; then
          echo "All load balancers are deleted from VPC ${self.set[2].value}"
          exit 0
        fi
        echo "Waiting for $remaining load balancer(s), attempt $attempt/60"
        sleep 10
      done
      echo "Timed out after 10 minutes waiting for load balancer deletion"
      exit 1
    EOT
  }

  # Keep NAT and private routes until Omni releases finish deleting their load balancers.
  depends_on = [
    aws_iam_role_policy.lbc,
    module.eks,
    module.vpc.natgw_ids,
    module.vpc.private_nat_gateway_route_ids,
    module.vpc.private_route_table_ids,
  ]
}