provider "aws" {
  region = var.region

  # Every AWS resource gets these tags, so the lab is easy to find in the console.
  default_tags {
    tags = {
      Project   = "hub-spoke-lab"
      ManagedBy = "terraform"
    }
  }
}

# The Cloud NGFW provider uses the same AWS credentials, assumes the role from
# 00-bootstrap, and calls the Cloud NGFW API in the lab region.
provider "cloudngfwaws" {
  host    = "api.${var.region}.aws.cloudngfw.paloaltonetworks.com"
  region  = var.region
  lfa_arn = var.ngfw_role_arn # local firewall admin
  lra_arn = var.ngfw_role_arn # local rulestack admin
}

data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
}
