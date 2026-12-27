# Transit Gateway with two route tables:
#   rt-spokes   : every spoke (and the VPN) -> 0.0.0.0/0 to the security VPC
#   rt-security : the security VPC -> routes back to every spoke

resource "aws_ec2_transit_gateway" "lab" {
  description                     = "lab-tgw"
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
  dns_support                     = "enable"
  vpn_ecmp_support                = "enable"

  tags = { Name = "lab-tgw" }
}

locals {
  # VPC name -> subnets the attachment lives in
  tgw_attachments = {
    sec     = ["sec-tgw"]
    inbound = ["inbound-tgw-a", "inbound-tgw-b"]
    web     = ["web-tgw"]
    app     = ["app-tgw"]
  }

  spokes = toset(["inbound", "web", "app"])
}

resource "aws_ec2_transit_gateway_vpc_attachment" "this" {
  for_each = local.tgw_attachments

  transit_gateway_id = aws_ec2_transit_gateway.lab.id
  vpc_id             = aws_vpc.this[each.key].id
  subnet_ids         = [for s in each.value : aws_subnet.this[s].id]

  # Appliance mode keeps both directions of a flow on the same firewall endpoint.
  appliance_mode_support = each.key == "sec" ? "enable" : "disable"

  transit_gateway_default_route_table_association = false
  transit_gateway_default_route_table_propagation = false

  tags = { Name = "att-${each.key}" }
}

resource "aws_ec2_transit_gateway_route_table" "spokes" {
  transit_gateway_id = aws_ec2_transit_gateway.lab.id
  tags               = { Name = "rt-spokes" }
}

resource "aws_ec2_transit_gateway_route_table" "security" {
  transit_gateway_id = aws_ec2_transit_gateway.lab.id
  tags               = { Name = "rt-security" }
}

# Spokes are associated with rt-spokes ...
resource "aws_ec2_transit_gateway_route_table_association" "spokes" {
  for_each = local.spokes

  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.this[each.key].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

# ... and rt-spokes sends everything to the security VPC.
resource "aws_ec2_transit_gateway_route" "spokes_default" {
  destination_cidr_block         = "0.0.0.0/0"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.this["sec"].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

# The security VPC is associated with rt-security ...
resource "aws_ec2_transit_gateway_route_table_association" "security" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.this["sec"].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.security.id
}

# ... which learns every spoke CIDR by propagation.
resource "aws_ec2_transit_gateway_route_table_propagation" "security" {
  for_each = local.spokes

  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.this[each.key].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.security.id
}
