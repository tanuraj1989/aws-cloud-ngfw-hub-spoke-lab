# Step 0: one IAM role that lets Terraform talk to the Cloud NGFW API.
# Run this once, before terraform/lab. Programmatic Access must be switched on
# in the Cloud NGFW console first (Tenant -> General -> Programmatic Access).

terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "eu-north-1"
}

data "aws_caller_identity" "current" {}

resource "aws_iam_role" "cloudngfw_terraform" {
  name = "cloudngfw-terraform"

  # Only the identity that runs Terraform may assume this role.
  # If you sign in with IAM Identity Center (SSO), put the SSO role ARN here instead
  # of the session ARN, or use "arn:aws:iam::<account-id>:root" for a lab account.
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = data.aws_caller_identity.current.arn }
      Action    = "sts:AssumeRole"
    }]
  })

  # Cloud NGFW reads these tags to decide what the role may do.
  tags = {
    CloudNGFWFirewallAdmin  = "Yes"
    CloudNGFWRulestackAdmin = "Yes"
  }
}

resource "aws_iam_role_policy_attachment" "invoke_api" {
  role       = aws_iam_role.cloudngfw_terraform.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonAPIGatewayInvokeFullAccess"
}

output "cloudngfw_role_arn" {
  description = "Put this in terraform/lab/terraform.tfvars as ngfw_role_arn"
  value       = aws_iam_role.cloudngfw_terraform.arn
}
