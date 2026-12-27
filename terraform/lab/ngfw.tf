# Cloud NGFW: rulestack -> prefix lists -> rules -> commit -> firewall -> log profile.
# The firewall references the commit, so Terraform creates it only after the commit.

resource "aws_cloudwatch_log_group" "ngfw" {
  name              = "PaloAltoCloudNGFW"
  retention_in_days = 7
}

resource "cloudngfwaws_rulestack" "lab" {
  name        = "lab-rulestack"
  scope       = "Local"
  account_id  = local.account_id
  description = "Hub-and-spoke lab, managed by Terraform"

  # URL Filtering is off by default in the console; here it is switched on from the start.
  profile_config {
    anti_spyware  = "BestPractice"
    anti_virus    = "BestPractice"
    vulnerability = "BestPractice"
    url_filtering = "BestPractice"
    file_blocking = "BestPractice"
  }
}

locals {
  prefix_lists = {
    "WEB-VPC"     = ["10.1.0.0/16"]
    "APP-VPC"     = ["10.2.0.0/16"]
    "INBOUND-VPC" = ["10.3.0.0/16"]
    "LOCAL"       = ["172.16.0.0/16"]
    "WEB-01"      = ["10.1.1.10/32"]
    "APP-01"      = ["10.2.1.10/32"]
    "INTERNAL"    = ["10.0.0.0/8", "172.16.0.0/16"]
  }

  # Empty list = "any". Rule 35 sits above rule 40, so "any" in rule 40
  # can't let east-west traffic through.
  rules = {
    "inbound-web"        = { priority = 10, src = ["INBOUND-VPC"], dst = ["WEB-01"], action = "Allow" }
    "web-to-app"         = { priority = 20, src = ["WEB-VPC"], dst = ["APP-01"], action = "Allow" }
    "local-to-app"       = { priority = 30, src = ["LOCAL"], dst = ["APP-VPC"], action = "Allow" }
    "block-internal"     = { priority = 35, src = [], dst = ["INTERNAL"], action = "DenySilent" }
    "spokes-to-internet" = { priority = 40, src = ["WEB-VPC", "APP-VPC"], dst = [], action = "Allow" }
    "deny-all"           = { priority = 100, src = [], dst = [], action = "DenySilent" }
  }
}

resource "cloudngfwaws_prefix_list" "this" {
  for_each = local.prefix_lists

  rulestack     = cloudngfwaws_rulestack.lab.name
  name          = each.key
  prefix_list   = each.value
  audit_comment = "terraform"
}

resource "cloudngfwaws_security_rule" "this" {
  for_each = local.rules

  rulestack = cloudngfwaws_rulestack.lab.name
  rule_list = "LocalRule"
  priority  = each.value.priority
  name      = each.key

  source {
    cidrs        = length(each.value.src) == 0 ? ["any"] : null
    prefix_lists = length(each.value.src) == 0 ? null : [for p in each.value.src : cloudngfwaws_prefix_list.this[p].name]
  }

  destination {
    cidrs        = length(each.value.dst) == 0 ? ["any"] : null
    prefix_lists = length(each.value.dst) == 0 ? null : [for p in each.value.dst : cloudngfwaws_prefix_list.this[p].name]
  }

  applications  = ["any"]
  protocol      = "application-default"
  action        = each.value.action
  logging       = true
  audit_comment = "terraform"
}

resource "cloudngfwaws_commit_rulestack" "lab" {
  rulestack = cloudngfwaws_rulestack.lab.name

  depends_on = [
    cloudngfwaws_prefix_list.this,
    cloudngfwaws_security_rule.this,
  ]
}

resource "cloudngfwaws_ngfw" "lab" {
  name        = "lab-ngfw"
  description = "Hub-and-spoke lab firewall"
  account_id  = local.account_id

  # One AZ, the AZ of the sec-fw subnet (AZ ID, e.g. eun1-az1, not the name).
  az_list = [aws_subnet.this["sec-fw"].availability_zone_id]

  # The step that was easy to miss in the console: our own account must be allowlisted
  # before a customer-managed endpoint can connect.
  allowlist_accounts = [local.account_id]

  # Reading the rulestack name from the commit makes the firewall wait for the commit.
  rulestack = cloudngfwaws_commit_rulestack.lab.rulestack
}

resource "cloudngfwaws_ngfw_log_profile" "lab" {
  ngfw       = cloudngfwaws_ngfw.lab.name
  account_id = cloudngfwaws_ngfw.lab.account_id

  log_destination {
    destination_type = "CloudWatchLogs"
    destination      = aws_cloudwatch_log_group.ngfw.name
    log_type         = "TRAFFIC"
  }

  log_destination {
    destination_type = "CloudWatchLogs"
    destination      = aws_cloudwatch_log_group.ngfw.name
    log_type         = "THREAT"
  }
}
