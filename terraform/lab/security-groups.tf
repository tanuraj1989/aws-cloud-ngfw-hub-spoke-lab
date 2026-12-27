# Security groups still protect each instance; the firewall adds inspection between VPCs.

resource "aws_security_group" "eic_web" {
  name        = "eic-web-sg"
  description = "EC2 Instance Connect endpoint in web-vpc"
  vpc_id      = aws_vpc.this["web"].id

  egress {
    description = "SSH to instances in web-vpc"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["10.1.0.0/16"]
  }
}

resource "aws_security_group" "eic_app" {
  name        = "eic-app-sg"
  description = "EC2 Instance Connect endpoint in app-vpc"
  vpc_id      = aws_vpc.this["app"].id

  egress {
    description = "SSH to instances in app-vpc"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["10.2.0.0/16"]
  }
}

resource "aws_security_group" "alb" {
  name        = "alb-sg"
  description = "Public ALB"
  vpc_id      = aws_vpc.this["inbound"].id

  ingress {
    description = "HTTP from the internet"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_security_group" "web" {
  name        = "web-sg"
  description = "web-01"
  vpc_id      = aws_vpc.this["web"].id

  ingress {
    description = "HTTP from the ALB subnets only"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["10.3.0.0/16"]
  }

  ingress {
    description     = "SSH from the Instance Connect endpoint"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.eic_web.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_security_group" "app" {
  name        = "app-sg"
  description = "app-01"
  vpc_id      = aws_vpc.this["app"].id

  ingress {
    description = "HTTP from web-vpc and on-prem"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["10.1.0.0/16", "172.16.0.0/16"]
  }

  ingress {
    description     = "SSH from the Instance Connect endpoint"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.eic_app.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_security_group" "db" {
  name        = "db-sg"
  description = "db-01"
  vpc_id      = aws_vpc.this["app"].id

  ingress {
    description     = "PostgreSQL port from app-01 only"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.app.id]
  }

  # In the console this source was app-sg by mistake; the endpoint's SG is what SSH comes from.
  ingress {
    description     = "SSH from the Instance Connect endpoint"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.eic_app.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_security_group" "vpn_gw" {
  name        = "vpn-gw-sg"
  description = "strongSwan on-prem simulator"
  vpc_id      = aws_vpc.this["local"].id

  ingress {
    description = "IKE"
    from_port   = 500
    to_port     = 500
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "IPsec NAT-T"
    from_port   = 4500
    to_port     = 4500
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "SSH from my IP"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.my_ip_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
