# Private OCI network used by both FastConnect and the Omni edge location.
# The subnet has no public IPs and uses NAT for bootstrap and image pulls.

locals {
  gcp_route_cidrs = distinct(concat(
    [var.gcp_subnet_cidr, var.gke_service_cidr],
    var.gke_pod_cidrs,
  ))

  common_tags = merge(var.tags, {
    "cast-omni:cluster-id" = var.cluster_id
  })
}

resource "oci_core_vcn" "vcn" {
  compartment_id = var.oci_compartment_id
  cidr_block     = var.oci_vcn_cidr
  display_name   = var.oci_vcn_name
  freeform_tags  = local.common_tags
}

resource "oci_core_nat_gateway" "nat" {
  compartment_id = var.oci_compartment_id
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${var.oci_vcn_name}-nat"
  freeform_tags  = local.common_tags
}

resource "oci_core_route_table" "private" {
  compartment_id = var.oci_compartment_id
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${var.oci_vcn_name}-private-rt"
  freeform_tags  = local.common_tags

  dynamic "route_rules" {
    for_each = local.gcp_route_cidrs
    content {
      destination       = route_rules.value
      destination_type  = "CIDR_BLOCK"
      network_entity_id = oci_core_drg.drg.id
    }
  }

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_nat_gateway.nat.id
  }
}

resource "oci_core_network_security_group" "omni" {
  compartment_id = var.oci_compartment_id
  vcn_id         = oci_core_vcn.vcn.id
  display_name   = "${var.oci_vcn_name}-omni"
  freeform_tags  = local.common_tags
}

# Omni node-to-node traffic within the VCN.
resource "oci_core_network_security_group_security_rule" "vcn_bgp" {
  network_security_group_id = oci_core_network_security_group.omni.id
  direction                 = "INGRESS"
  protocol                  = "6"
  source                    = var.oci_vcn_cidr
  source_type               = "CIDR_BLOCK"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = 179
      max = 179
    }
  }
}

resource "oci_core_network_security_group_security_rule" "vcn_fou" {
  network_security_group_id = oci_core_network_security_group.omni.id
  direction                 = "INGRESS"
  protocol                  = "17"
  source                    = var.oci_vcn_cidr
  source_type               = "CIDR_BLOCK"
  stateless                 = false

  udp_options {
    destination_port_range {
      min = 5555
      max = 5555
    }
  }
}

# Outbound HTTPS/HTTP for CAST AI, image registries, and OS packages.
resource "oci_core_network_security_group_security_rule" "internet_https" {
  network_security_group_id = oci_core_network_security_group.omni.id
  direction                 = "EGRESS"
  protocol                  = "6"
  destination               = "0.0.0.0/0"
  destination_type          = "CIDR_BLOCK"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = 443
      max = 443
    }
  }
}

resource "oci_core_network_security_group_security_rule" "internet_http" {
  network_security_group_id = oci_core_network_security_group.omni.id
  direction                 = "EGRESS"
  protocol                  = "6"
  destination               = "0.0.0.0/0"
  destination_type          = "CIDR_BLOCK"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = 80
      max = 80
    }
  }
}

resource "oci_core_network_security_group_security_rule" "gcp_konnectivity" {
  for_each = toset(local.gcp_route_cidrs)

  network_security_group_id = oci_core_network_security_group.omni.id
  direction                 = "EGRESS"
  protocol                  = "6"
  destination               = each.value
  destination_type          = "CIDR_BLOCK"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = 8132
      max = 8132
    }
  }
}

resource "oci_core_network_security_group_security_rule" "gcp_control_plane" {
  for_each = toset(local.gcp_route_cidrs)

  network_security_group_id = oci_core_network_security_group.omni.id
  direction                 = "EGRESS"
  protocol                  = "6"
  destination               = each.value
  destination_type          = "CIDR_BLOCK"
  stateless                 = false

  tcp_options {
    destination_port_range {
      min = 8443
      max = 8443
    }
  }
}

resource "oci_core_network_security_group_security_rule" "gcp_liqo_tunnel" {
  for_each = toset(local.gcp_route_cidrs)

  network_security_group_id = oci_core_network_security_group.omni.id
  direction                 = "EGRESS"
  protocol                  = "17"
  destination               = each.value
  destination_type          = "CIDR_BLOCK"
  stateless                 = false

  udp_options {
    destination_port_range {
      min = 51840
      max = 51840
    }
  }
}

resource "oci_core_subnet" "private" {
  compartment_id             = var.oci_compartment_id
  vcn_id                     = oci_core_vcn.vcn.id
  cidr_block                 = var.oci_subnet_cidr
  display_name               = var.oci_subnet_name
  route_table_id             = oci_core_route_table.private.id
  prohibit_public_ip_on_vnic = true
  freeform_tags              = local.common_tags
}
