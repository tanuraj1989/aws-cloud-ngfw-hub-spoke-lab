# Five VPCs, thirteen subnets, three internet gateways.
# web-vpc and app-vpc get no internet gateway: their only way out is the firewall.

locals {
  vpcs = {
    "sec"     = "10.0.0.0/16"
    "inbound" = "10.3.0.0/16"
    "web"     = "10.1.0.0/16"
    "app"     = "10.2.0.0/16"
    "local"   = "172.16.0.0/16"
  }

  subnets = {
    "sec-nat"       = { vpc = "sec", cidr = "10.0.0.0/24", az = "a" }
    "sec-fw"        = { vpc = "sec", cidr = "10.0.1.0/24", az = "a" }
    "sec-tgw"       = { vpc = "sec", cidr = "10.0.2.0/28", az = "a" }
    "inbound-pub-a" = { vpc = "inbound", cidr = "10.3.1.0/24", az = "a" }
    "inbound-pub-b" = { vpc = "inbound", cidr = "10.3.2.0/24", az = "b" }
    "inbound-tgw-a" = { vpc = "inbound", cidr = "10.3.0.0/28", az = "a" }
    "inbound-tgw-b" = { vpc = "inbound", cidr = "10.3.0.16/28", az = "b" }
    "web-tgw"       = { vpc = "web", cidr = "10.1.0.0/28", az = "a" }
    "web-app"       = { vpc = "web", cidr = "10.1.1.0/24", az = "a" }
    "app-tgw"       = { vpc = "app", cidr = "10.2.0.0/28", az = "a" }
    "app-backend"   = { vpc = "app", cidr = "10.2.1.0/24", az = "a" }
    "app-db"        = { vpc = "app", cidr = "10.2.2.0/24", az = "a" }
    "local-pub"     = { vpc = "local", cidr = "172.16.1.0/24", az = "a" }
  }
}

resource "aws_vpc" "this" {
  for_each = local.vpcs

  cidr_block           = each.value
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "${each.key}-vpc" }
}

resource "aws_subnet" "this" {
  for_each = local.subnets

  vpc_id            = aws_vpc.this[each.value.vpc].id
  cidr_block        = each.value.cidr
  availability_zone = "${var.region}${each.value.az}"

  tags = { Name = each.key }
}

resource "aws_internet_gateway" "this" {
  for_each = toset(["sec", "inbound", "local"])

  vpc_id = aws_vpc.this[each.key].id

  tags = { Name = "${each.key}-igw" }
}
