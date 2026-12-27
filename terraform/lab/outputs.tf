output "alb_url" {
  description = "Test 1: open this in a browser"
  value       = "http://${aws_lb.web.dns_name}"
}

output "vpn_gw_ssh" {
  description = "SSH to the on-prem box (tests 5 and 6)"
  value       = "ssh -i ~/.ssh/lab-key ubuntu@${aws_eip.vpn_gw.public_ip}"
}

output "ngfw_endpoint_service" {
  value = cloudngfwaws_ngfw.lab.endpoint_service_name
}

output "vpn_tunnel1_address" {
  value = aws_vpn_connection.local.tunnel1_address
}

output "instance_ids" {
  description = "For EC2 Instance Connect: aws ec2-instance-connect ssh --instance-id <id>"
  value       = { for k, v in aws_instance.server : k => v.id }
}
