# ==============================================================================
# OCI SIDE - NETWORK (VCN, IGW, NAT, SUBNETS, ROUTING, SECURITY)
# Two subnets:
#   - PRIVATE subnet (prohibit_public_ip_on_vnic = true) for workloads that
#     must never receive public IPs (e.g. CAST AI Omni edge locations -
#     Omni provisioning REQUIRES a private subnet). Outbound internet
#     (bootstrap, image pulls) goes through a NAT gateway.
#   - PUBLIC subnet for the test/debug VM, so it keeps a public IP for
#     direct SSH.
# Both use DEDICATED route tables and security lists (created below) instead
# of the VCN defaults, so this stack never adopts or replaces rules that
# might pre-exist on the VCN.
# ==============================================================================

# VCN
resource "oci_core_vcn" "vcn" {
  compartment_id = var.oci_compartment_id
  cidr_block     = var.oci_vcn_cidr
  display_name   = var.oci_vcn_name
}

# Internet Gateway - needed for direct SSH to the test VM's public IP
resource "oci_core_internet_gateway" "igw" {
  count          = var.oci_vm_public_ip ? 1 : 0
  compartment_id = var.oci_compartment_id
  vcn_id         = oci_core_vcn.vcn.id
  enabled        = true
  display_name   = "omnipoc-igw"
}

# NAT Gateway - outbound internet for the private subnet (workloads there
# need it for bootstrap and image pulls; they have no public IPs)
resource "oci_core_nat_gateway" "nat" {
  compartment_id = var.oci_compartment_id
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "omnipoc-nat-gw"
}

# ------------------------------------------------------------------------------
# PRIVATE SUBNET (no public IPs - e.g. CAST AI Omni edge location)
# ------------------------------------------------------------------------------

# Route table: GCP via DRG + internet via NAT
resource "oci_core_route_table" "subnet" {
  compartment_id = var.oci_compartment_id
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "omnipoc-private-rt"

  route_rules {
    destination       = var.gcp_subnet_cidr
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_drg.drg.id
  }

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_nat_gateway.nat.id
  }
}

# Security list: all ingress from GCP and from inside the VCN
resource "oci_core_security_list" "subnet" {
  compartment_id = var.oci_compartment_id
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "omnipoc-private-sl"

  egress_security_rules {
    destination = "0.0.0.0/0"
    protocol    = "all"
    stateless   = false
  }

  ingress_security_rules {
    source    = var.gcp_subnet_cidr
    protocol  = "all"
    stateless = false
  }

  ingress_security_rules {
    source    = var.oci_vcn_cidr
    protocol  = "all"
    stateless = false
  }
}

# Private subnet - prohibit_public_ip_on_vnic is REQUIRED by CAST AI Omni
# provisioning and is IMMUTABLE in OCI (changing it forces replacement)
resource "oci_core_subnet" "subnet" {
  compartment_id             = var.oci_compartment_id
  vcn_id                     = oci_core_vcn.vcn.id
  cidr_block                 = var.oci_subnet_cidr
  display_name               = var.oci_subnet_name
  route_table_id             = oci_core_route_table.subnet.id
  security_list_ids          = [oci_core_security_list.subnet.id]
  prohibit_public_ip_on_vnic = true
}

# ------------------------------------------------------------------------------
# PUBLIC SUBNET (test/debug VM)
# ------------------------------------------------------------------------------

# Route table: GCP via DRG + internet via IGW
resource "oci_core_route_table" "public" {
  compartment_id = var.oci_compartment_id
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "omnipoc-public-rt"

  route_rules {
    destination       = var.gcp_subnet_cidr
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_drg.drg.id
  }

  dynamic "route_rules" {
    for_each = var.oci_vm_public_ip ? [1] : []
    content {
      destination       = "0.0.0.0/0"
      destination_type  = "CIDR_BLOCK"
      network_entity_id = oci_core_internet_gateway.igw[0].id
    }
  }
}

# Security list: all ingress from GCP and VCN, plus SSH from anywhere when
# the test VM has a public IP
resource "oci_core_security_list" "public" {
  compartment_id = var.oci_compartment_id
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "omnipoc-public-sl"

  egress_security_rules {
    destination = "0.0.0.0/0"
    protocol    = "all"
    stateless   = false
  }

  ingress_security_rules {
    source    = var.gcp_subnet_cidr
    protocol  = "all"
    stateless = false
  }

  ingress_security_rules {
    source    = var.oci_vcn_cidr
    protocol  = "all"
    stateless = false
  }

  dynamic "ingress_security_rules" {
    for_each = var.oci_vm_public_ip ? [1] : []
    content {
      source    = "0.0.0.0/0"
      protocol  = "6" # TCP
      stateless = false
      tcp_options {
        min = 22
        max = 22
      }
    }
  }
}

# Public subnet hosting the test VM
resource "oci_core_subnet" "public" {
  compartment_id    = var.oci_compartment_id
  vcn_id            = oci_core_vcn.vcn.id
  cidr_block        = var.oci_public_subnet_cidr
  display_name      = var.oci_public_subnet_name
  route_table_id    = oci_core_route_table.public.id
  security_list_ids = [oci_core_security_list.public.id]
}
