# Walkthrough: centralized inspection with Palo Alto Cloud NGFW on AWS

This is the full build, step by step, in the order it was done. Every step names the console path. Most steps have a
screenshot; steps marked **No screenshot** are described in text only.

Region: **eu-north-1 (Stockholm)**. Everything sits in one Availability Zone (eu-north-1a), except the load balancer,
which AWS requires in two (eu-north-1a and eu-north-1b).

> In some screenshots the account name and ID in the top-right corner, a home IP address and a pre-shared key are blurred
> on purpose. All resources were deleted after the lab, so the IPs and IDs that remain visible are no longer in use.

## Contents

0. [Before you start](#0-before-you-start)
1. [VPCs, subnets and internet gateways](#1-vpcs-subnets-and-internet-gateways)
2. [Transit Gateway and its route tables](#2-transit-gateway-and-its-route-tables)
3. [VPC route tables](#3-vpc-route-tables)
4. [CloudWatch log group](#4-cloudwatch-log-group)
5. [Security groups](#5-security-groups)
6. [EC2 Instance Connect endpoints](#6-ec2-instance-connect-endpoints)
7. [Target group for the load balancer](#7-target-group-for-the-load-balancer)
8. [Simulated on-prem: vpn-gw and the customer gateway](#8-simulated-on-prem-vpn-gw-and-the-customer-gateway)
9. [Subscribe to Cloud NGFW and onboard the account](#9-subscribe-to-cloud-ngfw-and-onboard-the-account)
10. [Rulestack: prefix lists, rules, security services](#10-rulestack-prefix-lists-rules-security-services)
11. [Create the firewall](#11-create-the-firewall)
12. [Transit Gateway attachments, associations and routes](#12-transit-gateway-attachments-associations-and-routes)
13. [Firewall endpoint, NAT gateway and the remaining routes](#13-firewall-endpoint-nat-gateway-and-the-remaining-routes)
14. [Workloads and the load balancer](#14-workloads-and-the-load-balancer)
15. [Firewall logs to CloudWatch](#15-firewall-logs-to-cloudwatch)
16. [Site-to-Site VPN with strongSwan](#16-site-to-site-vpn-with-strongswan)
17. [Tests and evidence](#17-tests-and-evidence)
18. [Troubleshooting and lessons learned](#18-troubleshooting-and-lessons-learned)
19. [Tear down and cost](#19-tear-down-and-cost)

---

## Addressing plan

| VPC | Subnet | AZ | CIDR | What sits there |
|---|---|---|---|---|
| sec-vpc (10.0.0.0/16) | sec-nat | eu-north-1a | 10.0.0.0/24 | NAT gateway `nat-sec` |
| | sec-fw | eu-north-1a | 10.0.1.0/24 | Cloud NGFW endpoint `ngfw-endpoint` |
| | sec-tgw | eu-north-1a | 10.0.2.0/28 | Transit Gateway attachment |
| inbound-vpc (10.3.0.0/16) | inbound-pub-a | eu-north-1a | 10.3.1.0/24 | Application Load Balancer |
| | inbound-pub-b | eu-north-1b | 10.3.2.0/24 | Application Load Balancer |
| | inbound-tgw-a | eu-north-1a | 10.3.0.0/28 | Transit Gateway attachment |
| | inbound-tgw-b | eu-north-1b | 10.3.0.16/28 | Transit Gateway attachment |
| web-vpc (10.1.0.0/16) | web-tgw | eu-north-1a | 10.1.0.0/28 | Transit Gateway attachment |
| | web-app | eu-north-1a | 10.1.1.0/24 | web-01 10.1.1.10 |
| app-vpc (10.2.0.0/16) | app-tgw | eu-north-1a | 10.2.0.0/28 | Transit Gateway attachment |
| | app-backend | eu-north-1a | 10.2.1.0/24 | app-01 10.2.1.10 |
| | app-db | eu-north-1a | 10.2.2.0/24 | db-01 10.2.2.10 |
| local-vpc (172.16.0.0/16) | local-pub | eu-north-1a | 172.16.1.0/24 | vpn-gw (strongSwan) + Elastic IP |

web-vpc and app-vpc have **no internet gateway**. Their only way out is through the Transit Gateway and the firewall.

---

## 0. Before you start

**Budget alert.** **No screenshot.**
Billing and Cost Management → Budgets → Create budget → Cost budget → $10 per month → email alert. This lab costs a few
dollars per day while it runs, so the alert is a safety net.

**Account plan.** **No screenshot.**
On the AWS Free plan, AWS Marketplace subscriptions are blocked, and Cloud NGFW is sold through Marketplace. Upgrade the
account to the Paid plan first: on a Free plan account the console shows an *Upgrade plan* option (Billing and Cost Management). Existing credits stay on
the account.

**Key pair.** EC2 → Network & Security → Key pairs → Create key pair (RSA, .pem). It is used for the Ubuntu VPN box.

![Key pair](../screenshots/01-key-pair.png)

---

## 1. VPCs, subnets and internet gateways

**VPCs.** VPC → Your VPCs → Create VPC → *VPC only*. Create five: `sec-vpc` 10.0.0.0/16, `inbound-vpc` 10.3.0.0/16,
`web-vpc` 10.1.0.0/16, `app-vpc` 10.2.0.0/16, `local-vpc` 172.16.0.0/16.

![VPCs](../screenshots/02-vpcs.png)

**Subnets.** VPC → Subnets → Create subnet. Create the thirteen subnets from the addressing plan.

![Subnets](../screenshots/03-subnets.png)

**Internet gateways.** VPC → Internet gateways → Create internet gateway, then Actions → Attach to VPC. One each for
`sec-vpc`, `inbound-vpc` and `local-vpc`.

![Create internet gateway](../screenshots/04-igw-create.png)

![Attach internet gateway](../screenshots/05-igw-attach.png)

---

## 2. Transit Gateway and its route tables

VPC → Transit gateways → Create transit gateway. Name `lab-tgw`. **Untick** *Default route table association* and
*Default route table propagation*: the lab uses its own two route tables instead of one shared table.

![Create Transit Gateway](../screenshots/06-tgw-create.png)

VPC → Transit gateway route tables → Create transit gateway route table, twice, on `lab-tgw`:

- `TGW-route table-spokes` (called **rt-spokes** below)
- `TGW-route table-security` (called **rt-security** below)

![Create TGW route table](../screenshots/07-tgw-route-table-create.png)

They are filled in step 12, after the attachments exist. The idea:

| TGW route table | Associated attachments | Routes |
|---|---|---|
| rt-spokes | att-inbound, att-web, att-app, att-vpn | static 0.0.0.0/0 → att-sec |
| rt-security | att-sec | propagated 10.1.0.0/16, 10.2.0.0/16, 10.3.0.0/16; static 172.16.0.0/16 → att-vpn |

A spoke can only reach the security VPC. Only the security VPC knows the way back to each spoke. That is what puts the
firewall in every path between VPCs.

---

## 3. VPC route tables

VPC → Route tables → Create route table (name, VPC). Then **Routes → Edit routes**, and **Subnet associations → Edit subnet
associations**. Some routes point at the firewall endpoint and the NAT gateway, so they are added in step 13.

| Route table | VPC | Associated subnets | Routes besides local |
|---|---|---|---|
| rt-sec-tgw | sec-vpc | sec-tgw | 0.0.0.0/0 → ngfw-endpoint *(step 13)* |
| rt-sec-fw | sec-vpc | sec-fw | 10.0.0.0/8 → lab-tgw; 172.16.0.0/16 → lab-tgw; 0.0.0.0/0 → nat-sec *(step 13)* |
| rt-sec-nat | sec-vpc | sec-nat | 0.0.0.0/0 → sec IGW; 10.1.0.0/16 and 10.2.0.0/16 → ngfw-endpoint *(step 13)* |
| rt-inbound-pub | inbound-vpc | inbound-pub-a, inbound-pub-b | 0.0.0.0/0 → inbound IGW; 10.1.0.0/16 → lab-tgw |
| rt-web | web-vpc | web-app | 0.0.0.0/0 → lab-tgw |
| rt-app | app-vpc | app-backend, app-db | 0.0.0.0/0 → lab-tgw |
| rt-local | local-vpc | local-pub | 0.0.0.0/0 → local IGW |

The TGW subnets (`web-tgw`, `app-tgw`, `inbound-tgw-a/b`) stay on their VPC's main route table; the local route is enough.

The three route tables in sec-vpc are the key detail. The TGW subnet sends traffic to the endpoint. The endpoint's subnet
sends inspected traffic back to the TGW or on to the NAT gateway. The NAT subnet sends return traffic back through the
endpoint. With one shared table, traffic would skip the firewall or loop.

The first route added was the internet route in `rt-sec-nat`:

![rt-sec-nat internet route](../screenshots/08-rt-sec-nat-igw-route.png)

**No screenshot** for `rt-inbound-pub`, `rt-web`, `rt-app` and `rt-local` routes. They are added the same way:
Route tables → select the table → Routes → Edit routes → Add route → destination and target (Internet Gateway or Transit
Gateway) → Save changes.

---

## 4. CloudWatch log group

CloudWatch → Logs → Log groups → Create log group → name `PaloAltoCloudNGFW`, in eu-north-1. The firewall writes its
Traffic and Threat logs here (step 15).

![CloudWatch log group](../screenshots/09-cloudwatch-log-group.png)

---

## 5. Security groups

EC2 → Network & Security → Security groups → Create security group. Security groups still protect each instance; the
firewall adds inspection between VPCs on top.

| Security group | VPC | Inbound | Outbound |
|---|---|---|---|
| eic-web-sg | web-vpc | none | TCP 22 to 10.1.0.0/16 |
| eic-app-sg | app-vpc | none | TCP 22 to 10.2.0.0/16 |
| alb-sg | inbound-vpc | TCP 80 from 0.0.0.0/0 | all |
| web-sg | web-vpc | TCP 80 from 10.3.0.0/16; TCP 22 from eic-web-sg | all |
| app-sg | app-vpc | TCP 80 from 10.1.0.0/16 and 172.16.0.0/16; TCP 22 from eic-app-sg | all |
| db-sg | app-vpc | TCP 5432 from app-sg; TCP 22 from **eic-app-sg** | all |
| vpn-gw-sg | local-vpc | UDP 500 and UDP 4500 (IPsec, NAT-T); TCP 22 from your own IP | all |

![Security group rules](../screenshots/10-security-group.png)

`web-sg` accepts port 80 only from the inbound VPC: the load balancer is the one way in from the internet.

---

## 6. EC2 Instance Connect endpoints

The instances have no public IP. You reach them through EC2 Instance Connect endpoints.

VPC → PrivateLink and Lattice → Endpoints → Create endpoint → type **EC2 Instance Connect Endpoint**:

- `eic-web`: web-vpc, subnet web-app, security group eic-web-sg
- `eic-app`: app-vpc, subnet app-backend, security group eic-app-sg

![Endpoint type](../screenshots/11-eic-endpoint-type.png)

![Endpoint security group](../screenshots/12-eic-endpoint-sg.png)

![Instance Connect endpoints](../screenshots/13-eic-endpoints.png)

To open a shell later: EC2 → Instances → select → Connect → EC2 Instance Connect → *Connect using EC2 Instance Connect
Endpoint* → user `ec2-user`.

---

## 7. Target group for the load balancer

EC2 → Load Balancing → Target groups → Create target group:

- Target type **IP addresses** (web-01 lives in another VPC, so it is registered by IP)
- Name `tg-web`, HTTP 80, VPC inbound-vpc, health check path `/`

![Target type](../screenshots/14-target-group-type.png)

![Health check](../screenshots/15-target-group-health-check.png)

Register targets → Network *Other private IP address* → `10.1.1.10`, port 80 → Include as pending → Create.
Type the IP carefully: a trailing space in the field made the first attempt fail.

![Register IP target](../screenshots/16-target-group-register-ip.png)

![Target group created](../screenshots/17-target-group-created.png)

---

## 8. Simulated on-prem: vpn-gw and the customer gateway

An Ubuntu instance in `local-vpc` plays the on-prem firewall. It runs strongSwan in step 16.

EC2 → Launch instance → Ubuntu Server 24.04, t3.micro, the key pair from step 0, VPC local-vpc, subnet local-pub,
security group vpn-gw-sg. Its private IP in this build was 172.16.1.233.

![Launch vpn-gw](../screenshots/18-vpn-gw-launch.png)

EC2 → Elastic IPs → Allocate Elastic IP address → Actions → Associate → instance vpn-gw.

![Elastic IP](../screenshots/19-elastic-ip.png)

SSH to the Elastic IP as `ubuntu` with the key pair.

![SSH to vpn-gw](../screenshots/20-ssh-vpn-gw.png)

VPC → Virtual private network (VPN) → Customer gateways → Create customer gateway: name `cgw-local`, IP address = the
Elastic IP of vpn-gw. Routing is static, so the BGP ASN is not used.

![Create customer gateway](../screenshots/21-customer-gateway-create.png)

![Customer gateway](../screenshots/22-customer-gateway.png)

---

## 9. Subscribe to Cloud NGFW and onboard the account

**Subscribe.** AWS Marketplace → search "Cloud NGFW" → *Cloud NGFW Pay-As-You-Go* (with the 30-day free trial) →
View purchase options → Subscribe → Set up your account.

![Marketplace listing](../screenshots/23-marketplace-listing.png)

![Quick launch](../screenshots/24-marketplace-quick-launch.png)

**Create the tenant.** The Cloud NGFW registration page opens with your AWS account ID filled in. With no Strata Cloud
Manager billing code, choose *No*, enter your email and Save. The Cloud NGFW console opens.

![Create Cloud NGFW tenant](../screenshots/25-ngfw-tenant-create.png)

**Onboard the AWS account.** A local rulestack can't be created until the account is onboarded with cross-account roles:

![Rulestack needs an onboarded account](../screenshots/26-rulestack-needs-onboarding.png)

Click **Onboard AWS Account**. It opens a CloudFormation quick-create page in **us-east-1**
(not the lab region). Keep the parameters, name the stack (for example `PaloAltoNetworksCrossAccountRoleSetup`), tick the
IAM acknowledgement and Create stack. Wait for CREATE_COMPLETE.

![CloudFormation cross-account stack](../screenshots/27-cfn-cross-account-stack.png)

**Paste the role ARNs.** **No screenshot.**
The account stayed *Pending* after the stack finished. The fix: CloudFormation (us-east-1) → the stack → **Outputs** tab →
copy the role ARNs. Then Cloud NGFW console → Settings → AWS Accounts → select the account → **Manage Cross-Account Roles** →
paste each ARN in its field → Save. The status changes to **Success**.

---

## 10. Rulestack: prefix lists, rules, security services

Cloud NGFW console → Rulestacks → Create Local Rulestack → name `lab-rulestack`, region eu-north-1, your AWS account.

**Prefix lists.** lab-rulestack → Objects → Prefix Lists → Add.

![Prefix lists](../screenshots/28-prefix-lists.png)

| Name | Prefixes |
|---|---|
| WEB-VPC | 10.1.0.0/16 |
| APP-VPC | 10.2.0.0/16 |
| INBOUND-VPC | 10.3.0.0/16 |
| LOCAL | 172.16.0.0/16 |
| WEB-01 | 10.1.1.10/32 |
| APP-01 | 10.2.1.10/32 |
| INTERNAL | 10.0.0.0/8, 172.16.0.0/16 |

**Rules.** **No screenshot of the final rule list.** lab-rulestack → Rules → Add rule. Logging on for every rule.

| Priority | Name | Source | Destination | Application | Action |
|---|---|---|---|---|---|
| 10 | inbound-web | INBOUND-VPC | WEB-01 | any (application-default) | Allow |
| 20 | web-to-app | WEB-VPC | APP-01 | any (application-default) | Allow |
| 30 | local-to-app | LOCAL | APP-VPC | any (application-default) | Allow |
| 35 | block-internal | any | INTERNAL | any | Deny |
| 40 | spokes-to-internet | WEB-VPC, APP-VPC | any | any (application-default) | Allow |
| 100 | deny-all | any | any | any | Deny |

- The source of rule 10 is the inbound VPC, not the internet. The load balancer opens a new connection to web-01, so the
  firewall sees the load balancer's private addresses. The client IP travels in the `X-Forwarded-For` header.
- Rule 35 was added after test 3 showed a gap (see [lessons learned](#18-troubleshooting-and-lessons-learned)). Without it,
  rule 40's destination *any* also matched web-01 → db-01.
- `web-browsing` could not be selected in the application picker, so the allow rules use *any* with application-default.

**Security services.** lab-rulestack → Security Services. Anti-Spyware, Anti-Virus and Vulnerability Protection are on
**BestPractice** by default.

![Security services](../screenshots/29-security-services.png)

**URL Filtering.** **No screenshot.** URL Filtering is **off by default**. Same page → URL Filtering → BestPractice → Save.
Without it, test 8 is not blocked.

**Commit.** **No screenshot.** lab-rulestack → Validate → Commit. Nothing changes on the firewall until the commit finishes.
Do this after every rule change.

Full rulestack reference: [configs/cloud-ngfw/rulestack.md](../configs/cloud-ngfw/rulestack.md).

---

## 11. Create the firewall

Cloud NGFW console → NGFWs → Create Firewall:

- Name `lab-ngfw`, region eu-north-1, availability zone ID of eu-north-1a
- Tier Base, Change Protection as default
- Policy Manager: **Rulestack** → lab-rulestack
- Endpoint mode: **customer-managed** (you create the endpoint yourself in step 13)
- Egress NAT: off (the AWS NAT gateway does source NAT, so the path is easy to follow)

![Create firewall](../screenshots/30-create-firewall.png)

**Endpoint Management allowlist.** **No screenshot.** This field is easy to skip because it looks optional, but it is
required for customer-managed endpoints. NGFWs → lab-ngfw → Endpoint Management → add your AWS account ID to the
allowlist → Save. Without it, the endpoint in step 13 can't connect to the firewall's endpoint service.

Creating the firewall takes a while (CREATING → CREATE_COMPLETE). Build the Transit Gateway parts in the meantime.

---

## 12. Transit Gateway attachments, associations and routes

VPC → Transit gateway attachments → Create transit gateway attachment → type VPC, on lab-tgw:

| Attachment | VPC | Subnets | Option |
|---|---|---|---|
| att-sec | sec-vpc | sec-tgw | **Appliance mode support** on |
| att-inbound | inbound-vpc | inbound-tgw-a, inbound-tgw-b | |
| att-web | web-vpc | web-tgw | |
| att-app | app-vpc | app-tgw | |

Appliance mode keeps both directions of a flow on the same firewall endpoint AZ, so the firewall sees symmetric traffic.
The inbound VPC needs a TGW subnet in both AZs, because the load balancer sits in both.

![att-sec with appliance mode](../screenshots/31-tgw-attachment-appliance-mode.png)

![TGW attachments](../screenshots/32-tgw-attachments.png)

> In a few screenshots the Transit Gateway itself carries the Name tag `att-sec`. That was a tagging slip during the build;
> the Transit Gateway is `lab-tgw`.

**Associations.** Transit gateway route tables → rt-spokes → Associations → Create association → att-inbound, att-web,
att-app. rt-security → Associations → att-sec.

![rt-spokes associations](../screenshots/33-tgw-association.png)

**Static default route in rt-spokes.** rt-spokes → Routes → Create static route → 0.0.0.0/0 → att-sec.

![rt-spokes default route](../screenshots/34-tgw-static-route-spokes.png)

**Propagations into rt-security.** rt-security → Propagations → Create propagation → att-inbound, att-web, att-app.

![Propagation](../screenshots/35-tgw-propagation.png)

rt-security now has the three spoke CIDRs (10.1/16, 10.2/16, 10.3/16) as propagated routes:

![rt-security propagated routes](../screenshots/36-tgw-security-propagated-routes.png)

---

## 13. Firewall endpoint, NAT gateway and the remaining routes

**Firewall endpoint.** Cloud NGFW console → NGFWs → open lab-ngfw (status CREATE_COMPLETE) → copy its **endpoint service
name** from the firewall details. Then VPC → Endpoints → Create endpoint:

- Name `ngfw-endpoint`
- Type **Endpoint services that use NLBs and GWLBs**
- Paste the service name → Verify service
- VPC sec-vpc, subnet **sec-fw**

![Endpoint service](../screenshots/37-ngfw-endpoint-service.png)

![Endpoint subnet](../screenshots/38-ngfw-endpoint-subnet.png)

In AWS it shows as a **Gateway Load Balancer endpoint**. No firewall instance appears in the account, only this endpoint.
Palo Alto runs, scales and patches the firewall.

**NAT gateway.** VPC → NAT gateways → Create NAT gateway → name `nat-sec`, subnet **sec-nat**, connectivity Public →
Allocate Elastic IP.

![NAT gateway](../screenshots/39-nat-gateway.png)

**Finish the sec-vpc routes.**

`rt-sec-tgw`: 0.0.0.0/0 → Gateway Load Balancer Endpoint → ngfw-endpoint. Everything that arrives from the TGW goes to the
firewall first.

![rt-sec-tgw to endpoint](../screenshots/40-rt-sec-tgw-to-endpoint.png)

`rt-sec-fw`: 10.0.0.0/8 and 172.16.0.0/16 → lab-tgw; 0.0.0.0/0 → nat-sec. Inspected traffic goes back to the TGW or out to
the internet.

![rt-sec-fw routes](../screenshots/41-rt-sec-fw-routes.png)

`rt-sec-nat`: 10.1.0.0/16 and 10.2.0.0/16 → ngfw-endpoint. **No screenshot.** Route tables → rt-sec-nat → Routes → Edit
routes → Add route → destination 10.1.0.0/16, target Gateway Load Balancer Endpoint → ngfw-endpoint; repeat for
10.2.0.0/16. Return traffic from the internet passes the firewall again on its way back to the spokes.

**Check every subnet association.** Creating a route table does not associate it. Four associations were missing on the
first pass (rt-app, rt-sec-fw, rt-web, rt-sec-tgw), so those subnets used the main route table. The final state:

![Route tables and associations](../screenshots/42-route-tables-associations.png)

---

## 14. Workloads and the load balancer

**Instances.** EC2 → Launch instance → Amazon Linux 2023, t3.micro, no public IP. Network settings → Edit → Auto-assign
public IP *Disable* → Advanced network configuration → Primary IP.

| Name | VPC, subnet | Private IP | Security group | Script |
|---|---|---|---|---|
| web-01 | web-vpc, web-app | 10.1.1.10 | web-sg | [web-01.sh](../configs/user-data/web-01.sh) |
| app-01 | app-vpc, app-backend | 10.2.1.10 | app-sg | [app-01.sh](../configs/user-data/app-01.sh) |
| db-01 | app-vpc, app-db | 10.2.2.10 | db-sg | [db-01.sh](../configs/user-data/db-01.sh) |

Each script starts a small Python web server, so the instances need no internet access to come up. In this build the user
data field was skipped, so the servers were started by hand: connect with EC2 Instance Connect, run `sudo -i`, then paste
the script.

![app-01: start the server](../screenshots/43-app-01-start-server.png)

![db-01: listener on 5432](../screenshots/44-db-01-listener.png)

The servers run until reboot. After a reboot, run the last line of the script again as root.

**Application Load Balancer.** EC2 → Load balancers → Create load balancer → Application Load Balancer:

- Name `alb-web`, internet-facing, IPv4
- VPC inbound-vpc, subnets inbound-pub-a and inbound-pub-b
- Security group alb-sg
- Listener HTTP 80 → forward to tg-web

![ALB basic configuration](../screenshots/45-alb-basic.png)

![ALB network mapping](../screenshots/46-alb-network-mapping.png)

![ALB listener](../screenshots/47-alb-listener.png)

Wait until the target is **Healthy**. The health checks cross the firewall too (rule inbound-web). If the target stays
unhealthy, check that rule, the commit and the routes first.

![Target healthy](../screenshots/48-target-healthy.png)

Open the ALB's DNS name in a browser: the web tier answers (test 1).

![Test 1: web tier through the ALB](../screenshots/49-test1-web-tier.png)

---

## 15. Firewall logs to CloudWatch

Cloud NGFW console → NGFWs → lab-ngfw → Log & Metrics.

Before onboarding finished, *Linked AWS Accounts* was empty and the log destination couldn't be set:

![Log & Metrics before onboarding](../screenshots/50-log-settings-before-onboarding.png)

**Final settings.** **No screenshot.** After the account showed Success (step 9):

- Log Destination Type: **CloudWatch Log Group** (not None)
- Log Type: Traffic, Threat
- Policy Type: IAM Based Policy
- Linked AWS Accounts: your account
- Log Destination: `PaloAltoCloudNGFW`
- Enable CloudWatch Metrics: unticked in this lab
- Save

Logs appear a few minutes after the traffic. CloudWatch → Logs → **Log Analytics** → log group PaloAltoCloudNGFW → Run query:

![Traffic logs in CloudWatch](../screenshots/51-cloudwatch-traffic-logs.png)

Each record is JSON with the 5-tuple, App-ID result, matching rule and action:

![Log record detail](../screenshots/52-cloudwatch-log-detail.png)

Ready-made queries: [configs/cloudwatch/queries.md](../configs/cloudwatch/queries.md).

---

## 16. Site-to-Site VPN with strongSwan

AWS ends the VPN on the Transit Gateway. Only tunnel 1 is configured on the strongSwan side, with static routing.

**Create the VPN.** VPC → Site-to-Site VPN connections → Create VPN connection:

- Name `vpn-local`
- Target gateway type **Transit gateway** → lab-tgw
- Customer gateway: existing → cgw-local
- Routing options: **Static**
- Local IPv4 network CIDR 172.16.0.0/16 (on-prem side), Remote IPv4 network CIDR 10.0.0.0/8 (AWS side)

![Create VPN](../screenshots/53-vpn-create.png)

![VPN CIDRs](../screenshots/54-vpn-cidrs.png)

It takes several minutes to become Available. Then select the VPN → **Download configuration** → vendor Generic (or
strongSwan). From the file, note tunnel 1's outside IP and pre-shared key. **Keep this file private; it holds the keys.**

![Download VPN configuration](../screenshots/55-vpn-download-config.png)

**Route the VPN through the firewall.** The VPN creates its own TGW attachment (named `att-vpn` here).

rt-spokes → Associations → add att-vpn:

![att-vpn associated with rt-spokes](../screenshots/56-tgw-spokes-associations-vpn.png)

rt-security → Routes → Create static route → 172.16.0.0/16 → att-vpn. The route lists *2 attachments*: those are the two
tunnels of the same VPN connection, not two VPNs. It shows **Blackhole** until a tunnel is up:

![rt-security VPN route (blackhole before the tunnel is up)](../screenshots/57-tgw-security-vpn-route.png)

**strongSwan on vpn-gw.**

```bash
sudo apt update && sudo apt install -y strongswan
```

Write `/etc/ipsec.conf` and `/etc/ipsec.secrets` from the templates in
[configs/strongswan](../configs/strongswan/), with real values in place of every placeholder. `leftid` must be the
**Elastic IP**, not the private IP: AWS knows the customer gateway by its public address, and the instance sits behind
AWS's 1:1 NAT (so IPsec runs over NAT-T, UDP 4500).

![strongSwan configuration (PSK blurred)](../screenshots/58-strongswan-config.png)

```bash
sudo ipsec restart
sudo ipsec statusall
```

You want **ESTABLISHED** for the IKE SA and **INSTALLED, TUNNEL** for the child SA:

![IPsec tunnel up](../screenshots/59-ipsec-tunnel-up.png)

**No screenshot:** in the AWS console, Site-to-Site VPN connections → vpn-local → Tunnel details shows tunnel 1 **Up**
(tunnel 2 stays Down, as expected), and the 172.16.0.0/16 route in rt-security turns from Blackhole to **Active**.

vpn-gw's own traffic to 10.0.0.0/8 enters the tunnel, so this one box is also the on-prem test client.

---

## 17. Tests and evidence

Each test has a command, an expected result and a log that proves it. Full table and outputs:
[tests/test-results.md](../tests/test-results.md).

**Test 1, internet → web-01.** Shown in step 14 (screenshot 49). Traffic log: rule `inbound-web`, source = an ALB node in
10.3.x.x.

**Test 2, web-01 → app-01.** **No screenshot.** On web-01: `curl http://10.2.1.10` → "Backend API". Traffic log: rule
`web-to-app`.

**Test 3, web-01 → db-01 must fail.** On web-01: `curl --max-time 5 http://10.2.2.10:5432` → timeout.

![Test 3: timeout](../screenshots/63-test3-web-to-db-timeout.png)

The log shows rule `block-internal`, action `drop`, app `not-applicable`, one packet sent and nothing back:

![block-internal drop log](../screenshots/64-block-internal-drop-log.png)

**Test 4, app-01 → db-01.** **No screenshot.** On app-01: `curl http://10.2.2.10:5432` → "simulated database listener". No
firewall log: the flow stays inside app-vpc, so only the security group decides.

**Tests 5 and 6, on-prem over the VPN.** On vpn-gw: `curl http://10.2.1.10` → "Backend API" (rule `local-to-app`, source
172.16.1.233). Then `curl http://10.2.1.10/eicar.com.txt`: the HTTP headers arrive, then *Connection reset by peer*. The
file never arrives.

![Tests 5 and 6](../screenshots/60-test5-6-vpn-and-eicar.png)

Threat log: EICAR signature, action `reset-both`, rule `local-to-app`:

![EICAR threat log](../screenshots/61-eicar-threat-log.png)

![EICAR threat log detail](../screenshots/62-eicar-threat-log-detail.png)

**Test 7, app-01 → internet.** **No screenshot.** On app-01: `curl -I http://example.com` → `HTTP/1.1 200 OK`. The response
headers show a CDN edge in Stockholm. Traffic log: rule `spokes-to-internet`. Path: app-vpc → TGW → firewall → nat-sec → internet,
and back through the firewall.

**Test 8, malware URL.** **No screenshot** (terminal output in [test-results.md](../tests/test-results.md#test-8-output-trimmed)).
On app-01: `curl -v --max-time 10 http://urlfiltering.paloaltonetworks.com/test-malware` → `HTTP/1.1 503`, "Web Page
Blocked", Category: malware. This only works after URL Filtering is set to BestPractice (step 10). To find it in the logs:
`filter @message like /test-malware/`.

**Hit counts.** Cloud NGFW has no hit-count column, so count the logs: `stats count(*) as hits by rule, action`.

![Hit counts per rule](../screenshots/65-hit-counts.png)

---

## 18. Troubleshooting and lessons learned

Not everything worked the first time. These are the problems I actually ran into, roughly in the order I hit them, and
what fixed each one.

### Getting Cloud NGFW ready

My first try to subscribe in AWS Marketplace failed. The account was still on the AWS Free plan, and the Free plan does
not allow Marketplace subscriptions. I upgraded to the Paid plan, and my existing credits stayed on the account.

Next, the Cloud NGFW console would not let me create a local rulestack. It wanted the AWS account onboarded first. The
*Onboard AWS Account* button opened a CloudFormation template in us-east-1, and I ran it.

The stack finished, but the account stayed on *Pending*. The missing piece was linking the roles: I copied the role ARNs
from the stack's Outputs tab into Settings → AWS Accounts → Manage Cross-Account Roles. After that the status changed to
Success. The same thing blocked logging: until onboarding showed Success, *Linked AWS Accounts* in Log & Metrics was
empty. I had also left the destination type on None by mistake. Once onboarding was done, I set it to CloudWatch Log
Group and picked `PaloAltoCloudNGFW`.

When I created the firewall, I skipped the Endpoint Management allowlist because it looked optional. It is not optional
for a customer-managed endpoint: the endpoint could not connect until I added my own AWS account ID there.

### Building the network and the servers

At one point traffic was not reaching the firewall at all. Four of my route tables (rt-app, rt-sec-fw, rt-web and
rt-sec-tgw) had routes but no subnet associations, so those subnets were still using the VPC's main route table. Adding
the associations fixed it, and since then I check associations on every custom route table.

The servers did not start their web servers, because I had skipped the user data field when launching them. I connected
with EC2 Instance Connect, switched to root with `sudo -i` and ran the scripts by hand.

SSH to db-01 failed even though web-01 and app-01 worked. In db-sg I had allowed SSH from app-sg instead of from the
Instance Connect endpoint's security group. Changing the source to eic-app-sg solved it.

My first strongSwan config did not bring the tunnel up, because I had pasted the template with the placeholders still in
it. I rewrote both files with the real Elastic IP, the tunnel 1 address and the real pre-shared key, and the tunnel came
up.

### Firewall policy

The most useful finding came from test 3. web-01 to db-01 timed out, which looked right, but the firewall log said
`allow` on rule 40 `spokes-to-internet`. Rule 40 had destination *any*, and *any* includes private addresses too. Only
the database security group was stopping the traffic. I added an `INTERNAL` prefix list (10.0.0.0/8 and 172.16.0.0/16)
and rule 35 `block-internal` above rule 40.

My first version of rule 35 had source and destination the wrong way round (source INTERNAL, destination any). It
dropped all internet traffic from the spokes, and the logs showed `block-internal` drops towards public IPs. I changed it
to source any, destination INTERNAL, and committed again.

Test 8 first showed the malware test page instead of blocking it. URL Filtering is not enabled by default in a Cloud
NGFW rulestack, unlike Anti-Virus, Anti-Spyware and Vulnerability Protection. I set it to BestPractice and committed,
and after that the page was blocked.

### Tearing it down

Deleting the firewall failed while my customer-managed endpoint still existed, and deleting the endpoint failed while
routes in rt-sec-tgw and rt-sec-nat still pointed at it. So the order is routes first, then the endpoint, then the
firewall.

I also cancelled the Marketplace subscription before deleting the rulestack, and after that the rulestack would not
delete. Next time I will delete the rulestack first and cancel the subscription last.

### What I'm taking away

1. **Without zones, I had to think about "any" differently.** On-prem, my internet rules point at the untrust zone, so
   they can never match traffic between my own networks. Cloud NGFW has no zones, so the same habit gave me a rule that
   also allowed web-01 to reach the database. It took me a while to see it, because the test looked fine. Now I put an
   explicit internal block above any internet rule.
2. **I trust the log more than the test.** A timeout only tells me that something stopped the packet, not what stopped
   it. The firewall log told me the real story every time, and it is what I would show anyone who asks for proof.
3. **In the cloud, routing is the cabling.** On-prem I can see the cable that puts the firewall in the path. Here the
   firewall is only in the path because the route tables say so, and a missing association fails quietly. That is the
   main reason I wrote the whole lab again in Terraform afterwards.

---

## 19. Tear down and cost

When the tests were done, I deleted everything so nothing would keep billing: the EC2 instances, the load balancer and
target group, the firewall endpoint, the firewall, the NAT gateway, the VPN connection and customer gateway, the Transit
Gateway with its attachments, the Elastic IPs, the internet gateways and all five VPCs. I also deleted the CloudWatch log
group and cancelled the Cloud NGFW subscription in AWS Marketplace. One empty rulestack is still listed in the Cloud NGFW
console: it would not delete after I had cancelled the subscription, and it costs nothing.

The next day I checked Billing and Cost Explorer to make sure nothing from the lab was still running.

**Total cost: US$6.44** in AWS usage for the whole lab, over about three days of building and testing (AWS Cost Explorer,
December 2026). Most of it was VPC charges, that is the Transit Gateway attachments, the VPN connection, the NAT gateway
and public IPv4 addresses, followed by the load balancer and EC2. My account credits covered all of it, so nothing was
charged to my card. Cloud NGFW itself ran on its 30-day free trial.
