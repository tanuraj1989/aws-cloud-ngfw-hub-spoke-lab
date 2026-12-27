# Instance Connect endpoints, web-01 / app-01 / db-01, and the public ALB.

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_ec2_instance_connect_endpoint" "web" {
  subnet_id          = aws_subnet.this["web-app"].id
  security_group_ids = [aws_security_group.eic_web.id]
  preserve_client_ip = false # SSH then arrives from the endpoint, so web-sg can trust eic-web-sg
  tags               = { Name = "eic-web" }
}

resource "aws_ec2_instance_connect_endpoint" "app" {
  subnet_id          = aws_subnet.this["app-backend"].id
  security_group_ids = [aws_security_group.eic_app.id]
  preserve_client_ip = false
  tags               = { Name = "eic-app" }
}

locals {
  servers = {
    "web-01" = { subnet = "web-app", ip = "10.1.1.10", sg = aws_security_group.web.id }
    "app-01" = { subnet = "app-backend", ip = "10.2.1.10", sg = aws_security_group.app.id }
    "db-01"  = { subnet = "app-db", ip = "10.2.2.10", sg = aws_security_group.db.id }
  }
}

resource "aws_instance" "server" {
  for_each = local.servers

  ami                         = data.aws_ssm_parameter.al2023.value
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.this[each.value.subnet].id
  private_ip                  = each.value.ip
  vpc_security_group_ids      = [each.value.sg]
  associate_public_ip_address = false

  # Same start-up scripts as the console lab (configs/user-data in the repo).
  user_data                   = file("${path.module}/../../configs/user-data/${each.key}.sh")
  user_data_replace_on_change = true

  metadata_options {
    http_tokens = "required"
  }

  tags = { Name = each.key }
}

# --- Public ALB in inbound-vpc -------------------------------------------------

resource "aws_lb" "web" {
  name               = "alb-web"
  load_balancer_type = "application"
  internal           = false
  security_groups    = [aws_security_group.alb.id]
  subnets = [
    aws_subnet.this["inbound-pub-a"].id,
    aws_subnet.this["inbound-pub-b"].id,
  ]
}

resource "aws_lb_target_group" "web" {
  name        = "tg-web"
  port        = 80
  protocol    = "HTTP"
  target_type = "ip"
  vpc_id      = aws_vpc.this["inbound"].id

  health_check {
    path    = "/"
    matcher = "200"
  }
}

# web-01 lives in another VPC, so it is registered by IP with availability_zone = "all".
resource "aws_lb_target_group_attachment" "web_01" {
  target_group_arn  = aws_lb_target_group.web.arn
  target_id         = aws_instance.server["web-01"].private_ip
  port              = 80
  availability_zone = "all"
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.web.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }
}
