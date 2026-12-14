# HA VPN between GCP (europe-west3) and AWS (eu-central-1).
# HA VPN requires a Cloud Router; routes are exchanged with BGP.
# Each GCP HA VPN interface peers with its own AWS VPN connection (tunnel1).

resource "google_compute_ha_vpn_gateway" "aws" {
  name    = "${var.name_prefix}-ha-vpn"
  network = google_compute_network.vpc.id
  region  = var.gcp_region
}

resource "aws_vpn_gateway" "gcp" {
  vpc_id          = aws_vpc.edge.id
  amazon_side_asn = var.aws_bgp_asn

  tags = {
    Name = "${var.name_prefix}-to-gcp"
  }
}

resource "aws_customer_gateway" "gcp" {
  count = 2

  bgp_asn    = var.gcp_router_asn
  ip_address = google_compute_ha_vpn_gateway.aws.vpn_interfaces[count.index].ip_address
  type       = "ipsec.1"

  tags = {
    Name = "${var.name_prefix}-gcp-if${count.index}"
  }
}

resource "aws_vpn_connection" "gcp" {
  count = 2

  vpn_gateway_id      = aws_vpn_gateway.gcp.id
  customer_gateway_id = aws_customer_gateway.gcp[count.index].id
  type                = "ipsec.1"
  static_routes_only  = false

  tags = {
    Name = "${var.name_prefix}-to-gcp-${count.index}"
  }
}

resource "aws_vpn_gateway_route_propagation" "private" {
  vpn_gateway_id = aws_vpn_gateway.gcp.id
  route_table_id = aws_route_table.private.id
}

resource "google_compute_external_vpn_gateway" "aws" {
  name            = "${var.name_prefix}-aws-peer"
  redundancy_type = "TWO_IPS_REDUNDANCY"
  description     = "AWS VPN outside IPs for HA VPN"

  interface {
    id         = 0
    ip_address = aws_vpn_connection.gcp[0].tunnel1_address
  }

  interface {
    id         = 1
    ip_address = aws_vpn_connection.gcp[1].tunnel1_address
  }
}

resource "google_compute_vpn_tunnel" "to_aws" {
  count = 2

  name                            = "${var.name_prefix}-to-aws-${count.index}"
  region                          = var.gcp_region
  vpn_gateway                     = google_compute_ha_vpn_gateway.aws.id
  vpn_gateway_interface           = count.index
  peer_external_gateway           = google_compute_external_vpn_gateway.aws.id
  peer_external_gateway_interface = count.index
  shared_secret                   = aws_vpn_connection.gcp[count.index].tunnel1_preshared_key
  router                          = google_compute_router.router.id

  ike_version = 2
}

resource "google_compute_router_interface" "aws" {
  count = 2

  name       = "${var.name_prefix}-aws-if${count.index}"
  router     = google_compute_router.router.name
  region     = var.gcp_region
  ip_range   = "${aws_vpn_connection.gcp[count.index].tunnel1_cgw_inside_address}/30"
  vpn_tunnel = google_compute_vpn_tunnel.to_aws[count.index].name
}

resource "google_compute_router_peer" "aws" {
  count = 2

  name                      = "${var.name_prefix}-aws-peer${count.index}"
  router                    = google_compute_router.router.name
  region                    = var.gcp_region
  peer_ip_address           = aws_vpn_connection.gcp[count.index].tunnel1_vgw_inside_address
  peer_asn                  = var.aws_bgp_asn
  advertised_route_priority = 100
  interface                 = google_compute_router_interface.aws[count.index].name

  advertise_mode = "CUSTOM"
  advertised_ip_ranges {
    range       = var.gcp_vpc_cidr
    description = "GKE node subnet"
  }
  advertised_ip_ranges {
    range       = var.gcp_pods_cidr
    description = "GKE pods"
  }
  advertised_ip_ranges {
    range       = var.gcp_services_cidr
    description = "GKE services"
  }
}
