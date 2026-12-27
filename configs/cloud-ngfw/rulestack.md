# Cloud NGFW rulestack: `lab-rulestack`

Local rulestack, created in the Cloud NGFW console (Rulestacks → Create Local Rulestack), region eu-north-1.
Attached to firewall `lab-ngfw`. Every change needs **Validate → Commit** before it takes effect.

## Prefix lists (Rulestack → Objects → Prefix Lists)

| Name | Prefixes | Used for |
|---|---|---|
| `WEB-VPC` | 10.1.0.0/16 | Web tier VPC |
| `APP-VPC` | 10.2.0.0/16 | App + DB VPC |
| `INBOUND-VPC` | 10.3.0.0/16 | VPC with the public ALB |
| `LOCAL` | 172.16.0.0/16 | Simulated on-prem (over the VPN) |
| `WEB-01` | 10.1.1.10/32 | web-01 |
| `APP-01` | 10.2.1.10/32 | app-01 |
| `INTERNAL` | 10.0.0.0/8, 172.16.0.0/16 | Every private range in the lab |

## Security rules (Rulestack → Rules), top to bottom

| Priority | Name | Source | Destination | Application | Port | Action | Logging |
|---|---|---|---|---|---|---|---|
| 10 | `inbound-web` | INBOUND-VPC | WEB-01 | any | application-default | Allow | On |
| 20 | `web-to-app` | WEB-VPC | APP-01 | any | application-default | Allow | On |
| 30 | `local-to-app` | LOCAL | APP-VPC | any | application-default | Allow | On |
| 35 | `block-internal` | any | INTERNAL | any | application-default | Deny | On |
| 40 | `spokes-to-internet` | WEB-VPC, APP-VPC | any | any | application-default | Allow | On |
| 100 | `deny-all` | any | any | any | application-default | Deny | On |

Why rule 35 exists: rule 40 has destination **any**, and "any" also matches private addresses.
Without rule 35, web-01 → db-01 (10.2.2.10:5432) matched `spokes-to-internet` and was **allowed by the firewall**;
only the db-01 security group stopped it. Rule 35 sits above rule 40, so east-west traffic that rules 10–30
don't allow is dropped and logged before it can reach the internet rule.

Rule 35 must be **Source any → Destination INTERNAL**. The first version was written the other way round
(Source INTERNAL → Destination any). That matched every flow from the VPCs, including internet egress, and the logs showed
`block-internal` drops towards public IPs.

Note on applications: `web-browsing` could not be picked in the rule's application list in this tenant, so the rules use
`any` with application-default. App-ID still identifies the traffic (the logs show `web-browsing`). In production, pin
each allow rule to its applications and ports.

## Security services (Rulestack → Security Services)

| Profile | Setting | Note |
|---|---|---|
| Anti-Spyware | BestPractice | on by default |
| Anti-Virus | BestPractice | on by default; blocks the EICAR test file (test 6) |
| Vulnerability Protection | BestPractice | on by default |
| URL Filtering | BestPractice | **off by default**; turned on for test 8 |

## Firewall `lab-ngfw` (NGFWs → Create Firewall)

| Setting | Value |
|---|---|
| Region | eu-north-1 |
| Tier | Base |
| Managed by | Rulestack (`lab-rulestack`) |
| Endpoint mode | Customer-managed (one endpoint in subnet `sec-fw`, one AZ) |
| Endpoint Management | Allowlist your own AWS account ID (required, or the endpoint can't connect) |
| Egress NAT | Off (an AWS NAT gateway does source NAT) |
| Log & Metrics | CloudWatch Log Group `PaloAltoCloudNGFW`, log types Traffic + Threat, IAM-based policy, linked account |
