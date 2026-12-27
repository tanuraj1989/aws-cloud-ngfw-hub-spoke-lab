# Firewall endpoint, NAT gateway, and every VPC route table with its associations.

resource "aws_vpc_endpoint" "ngfw" {
  vpc_id            = aws_vpc.this["sec"].id
  service_name      = cloudngfwaws_ngfw.lab.endpoint_service_name
  vpc_endpoint_type = "GatewayLoadBalancer"
  subnet_ids        = [aws_subnet.this["sec-fw"].id]

  tags = { Name = "ngfw-endpoint" }
}

resource "aws_eip" "nat" {
  domain = "vpc"
  tags   = { Name = "eip-nat-sec" }
}

resource "aws_nat_gateway" "sec" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.this["sec-nat"].id

  tags = { Name = "nat-sec" }

  depends_on = [aws_internet_gateway.this]
}

# --- Route tables and subnet associations -------------------------------------
# In the console four associations were forgotten. Here each one is a line of code.

locals {
  route_tables = {
    "rt-sec-tgw"     = "sec"
    "rt-sec-fw"      = "sec"
    "rt-sec-nat"     = "sec"
    "rt-inbound-pub" = "inbound"
    "rt-web"         = "web"
    "rt-app"         = "app"
    "rt-local"       = "local"
  }

  # subnet -> route table
  rt_associations = {
    "sec-tgw"       = "rt-sec-tgw"
    "sec-fw"        = "rt-sec-fw"
    "sec-nat"       = "rt-sec-nat"
    "inbound-pub-a" = "rt-inbound-pub"
    "inbound-pub-b" = "rt-inbound-pub"
    "web-app"       = "rt-web"
    "app-backend"   = "rt-app"
    "app-db"        = "rt-app"
    "local-pub"     = "rt-local"
  }
}

resource "aws_route_table" "this" {
  for_each = local.route_tables

  vpc_id = aws_vpc.this[each.value].id
  tags   = { Name = each.key }
}

resource "aws_route_table_association" "this" {
  for_each = local.rt_associations

  subnet_id      = aws_subnet.this[each.key].id
  route_table_id = aws_route_table.this[each.value].id
}

# --- sec-vpc: TGW -> endpoint -> TGW or NAT -----------------------------------

resource "aws_route" "sec_tgw_to_fw" {
  route_table_id         = aws_route_table.this["rt-sec-tgw"].id
  destination_cidr_block = "0.0.0.0/0"
  vpc_endpoint_id        = aws_vpc_endpoint.ngfw.id
}

resource "aws_route" "sec_fw_to_tgw" {
  for_each = toset(["10.0.0.0/8", "172.16.0.0/16"])

  route_table_id         = aws_route_table.this["rt-sec-fw"].id
  destination_cidr_block = each.value
  transit_gateway_id     = aws_ec2_transit_gateway.lab.id

  depends_on = [aws_ec2_transit_gateway_vpc_attachment.this]
}

resource "aws_route" "sec_fw_to_nat" {
  route_table_id         = aws_route_table.this["rt-sec-fw"].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.sec.id
}

resource "aws_route" "sec_nat_to_igw" {
  route_table_id         = aws_route_table.this["rt-sec-nat"].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this["sec"].id
}

# Return traffic from the internet goes back through the firewall.
resource "aws_route" "sec_nat_to_fw" {
  for_each = toset(["10.1.0.0/16", "10.2.0.0/16"])

  route_table_id         = aws_route_table.this["rt-sec-nat"].id
  destination_cidr_block = each.value
  vpc_endpoint_id        = aws_vpc_endpoint.ngfw.id
}

# --- Spokes --------------------------------------------------------------------

resource "aws_route" "inbound_to_igw" {
  route_table_id         = aws_route_table.this["rt-inbound-pub"].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this["inbound"].id
}

resource "aws_route" "inbound_to_web" {
  route_table_id         = aws_route_table.this["rt-inbound-pub"].id
  destination_cidr_block = "10.1.0.0/16"
  transit_gateway_id     = aws_ec2_transit_gateway.lab.id

  depends_on = [aws_ec2_transit_gateway_vpc_attachment.this]
}

resource "aws_route" "spoke_default" {
  for_each = toset(["rt-web", "rt-app"])

  route_table_id         = aws_route_table.this[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  transit_gateway_id     = aws_ec2_transit_gateway.lab.id

  depends_on = [aws_ec2_transit_gateway_vpc_attachment.this]
}

resource "aws_route" "local_to_igw" {
  route_table_id         = aws_route_table.this["rt-local"].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this["local"].id
}
