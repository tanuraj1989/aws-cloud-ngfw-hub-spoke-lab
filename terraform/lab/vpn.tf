# Simulated on-prem: Elastic IP -> customer gateway -> Site-to-Site VPN on the TGW
# -> vpn-gw (Ubuntu + strongSwan) configured by user data with the tunnel IP and PSK.

data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

resource "aws_key_pair" "lab" {
  key_name   = "lab-key"
  public_key = file(pathexpand(var.public_key_path))
}

# The EIP exists before the instance, so the customer gateway and the VPN can use it.
resource "aws_eip" "vpn_gw" {
  domain = "vpc"
  tags   = { Name = "eip-vpn-gw" }
}

resource "aws_customer_gateway" "local" {
  bgp_asn    = 65000 # not used with static routing
  ip_address = aws_eip.vpn_gw.public_ip
  type       = "ipsec.1"
  tags       = { Name = "cgw-local" }
}

resource "aws_vpn_connection" "local" {
  customer_gateway_id = aws_customer_gateway.local.id
  transit_gateway_id  = aws_ec2_transit_gateway.lab.id
  type                = "ipsec.1"
  static_routes_only  = true

  local_ipv4_network_cidr  = "172.16.0.0/16" # on-prem side
  remote_ipv4_network_cidr = "10.0.0.0/8"    # AWS side

  # Pin tunnel 1 to what strongSwan offers: IKEv2, AES256, SHA2-256, DH group 14.
  tunnel1_ike_versions                 = ["ikev2"]
  tunnel1_phase1_encryption_algorithms = ["AES256"]
  tunnel1_phase1_integrity_algorithms  = ["SHA2-256"]
  tunnel1_phase1_dh_group_numbers      = [14]
  tunnel1_phase2_encryption_algorithms = ["AES256"]
  tunnel1_phase2_integrity_algorithms  = ["SHA2-256"]
  tunnel1_phase2_dh_group_numbers      = [14]

  tags = { Name = "vpn-local" }
}

# The VPN gets its own TGW attachment: associate it with rt-spokes like any spoke ...
resource "aws_ec2_transit_gateway_route_table_association" "vpn" {
  transit_gateway_attachment_id  = aws_vpn_connection.local.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

# ... and give rt-security a static route back to on-prem.
resource "aws_ec2_transit_gateway_route" "to_local" {
  destination_cidr_block         = "172.16.0.0/16"
  transit_gateway_attachment_id  = aws_vpn_connection.local.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.security.id
}

resource "aws_instance" "vpn_gw" {
  ami                         = data.aws_ssm_parameter.ubuntu.value
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.this["local-pub"].id
  private_ip                  = "172.16.1.10"
  vpc_security_group_ids      = [aws_security_group.vpn_gw.id]
  key_name                    = aws_key_pair.lab.key_name
  associate_public_ip_address = false

  # Terraform reads tunnel 1's IP and PSK from the VPN and writes them into the config.
  # No copy-paste from a downloaded file.
  user_data = templatefile("${path.module}/templates/strongswan.sh.tftpl", {
    cgw_ip      = aws_eip.vpn_gw.public_ip
    tunnel1_ip  = aws_vpn_connection.local.tunnel1_address
    tunnel1_psk = aws_vpn_connection.local.tunnel1_preshared_key
  })
  user_data_replace_on_change = true

  metadata_options {
    http_tokens = "required"
  }

  tags = { Name = "vpn-gw" }
}

resource "aws_eip_association" "vpn_gw" {
  instance_id   = aws_instance.vpn_gw.id
  allocation_id = aws_eip.vpn_gw.id
}
