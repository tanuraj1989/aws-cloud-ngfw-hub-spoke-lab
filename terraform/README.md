# Terraform version of the lab

The same lab as the [console walkthrough](../docs/WALKTHROUGH.md), as code: about 110 resources, one `terraform apply`
to build, one `terraform destroy` to remove everything in dependency order.

> Status: written against the `hashicorp/aws` 6.x and `paloaltonetworks/cloudngfwaws` 2.x provider docs, not yet run
> end to end. Run `terraform validate` first; Cloud NGFW argument names can differ between provider versions.

## One-time steps outside Terraform

1. AWS account on a paid plan, with a budget alert.
2. AWS Marketplace: subscribe to Cloud NGFW Pay-As-You-Go and create the tenant.
3. Cloud NGFW console: onboard the AWS account (CloudFormation cross-account stack in us-east-1, then link the role ARNs).
4. Cloud NGFW console: Tenant → General → **Programmatic Access** on.

## Run

```powershell
$env:AWS_PROFILE = "lab"
ssh-keygen -t ed25519 -f $HOME\.ssh\lab-key

cd terraform\00-bootstrap          # IAM role tagged CloudNGFWFirewallAdmin / CloudNGFWRulestackAdmin
terraform init
terraform apply                    # note the output cloudngfw_role_arn

cd ..\lab
copy terraform.tfvars.example terraform.tfvars   # fill in role ARN and your IP
terraform init
terraform validate
terraform plan -out lab.tfplan
terraform apply lab.tfplan
terraform output
```

Tear down:

```powershell
terraform destroy
```

Then cancel the Marketplace subscription and delete the onboarding stack if you are done for good.

## Files

| File | What it builds |
|---|---|
| `00-bootstrap/main.tf` | IAM role for the Cloud NGFW API (programmatic access) |
| `lab/network.tf` | 5 VPCs, 13 subnets, 3 internet gateways |
| `lab/tgw.tf` | Transit Gateway, 4 VPC attachments, rt-spokes and rt-security |
| `lab/ngfw.tf` | CloudWatch log group, rulestack, prefix lists, 6 rules, commit, firewall, log profile |
| `lab/routing.tf` | Firewall endpoint, NAT gateway, 7 route tables, associations, routes |
| `lab/security-groups.tf` | 7 security groups |
| `lab/compute.tf` | Instance Connect endpoints, web-01, app-01, db-01, ALB |
| `lab/vpn.tf` | Elastic IP, customer gateway, Site-to-Site VPN, vpn-gw with strongSwan user data |
| `lab/templates/strongswan.sh.tftpl` | strongSwan config, filled with the tunnel IP and PSK by Terraform |

## Never commit

`terraform.tfstate*` (holds the VPN pre-shared key), `terraform.tfvars`, `.terraform/`, `*.tfplan`.
They are in the repo's `.gitignore`. Do commit `.terraform.lock.hcl`.
