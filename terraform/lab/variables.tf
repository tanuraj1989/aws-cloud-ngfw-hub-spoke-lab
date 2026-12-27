variable "region" {
  description = "AWS region for the whole lab"
  type        = string
  default     = "eu-north-1"
}

variable "ngfw_role_arn" {
  description = "IAM role ARN from terraform/00-bootstrap (output cloudngfw_role_arn)"
  type        = string
}

variable "my_ip_cidr" {
  description = "Your public IP as /32, allowed to SSH to vpn-gw. Example: 203.0.113.25/32"
  type        = string
}

variable "public_key_path" {
  description = "Path to the SSH public key for vpn-gw"
  type        = string
  default     = "~/.ssh/lab-key.pub"
}

variable "instance_type" {
  description = "EC2 size for all four instances"
  type        = string
  default     = "t3.micro"
}
