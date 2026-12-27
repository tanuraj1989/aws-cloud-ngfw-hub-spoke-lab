# AWS hub-and-spoke inspection with Palo Alto Cloud NGFW

Hands-on lab: a hub-and-spoke network on AWS where **one Palo Alto Networks Cloud NGFW** inspects every flow between the
internet, the application VPCs and a simulated on-prem site connected over IPsec. Built from scratch in the AWS console
and the Cloud NGFW console, tested end to end, then torn down. I built this lab manually in the AWS console on purpose. The same setup can be deployed with Terraform, but I wanted to understand each component and how the pieces connect before automating it.

![Topology](diagrams/topology.png)

| | |
|---|---|
| Cloud | AWS, eu-north-1 (Stockholm) |
| Firewall | Palo Alto Networks Cloud NGFW for AWS, local rulestack, customer-managed endpoint |
| Transport | AWS Transit Gateway with two route tables, appliance mode on the security attachment |
| Hybrid | AWS Site-to-Site VPN on the Transit Gateway, strongSwan (IKEv2) as the on-prem peer |
| Logging | Cloud NGFW Traffic and Threat logs to CloudWatch Logs |
| Result | 8 of 8 tests passed |

> This is a lab, not a production design. All resources have been deleted. Account IDs, a home IP and the VPN pre-shared
> key are blurred in the screenshots. Not affiliated with Palo Alto Networks or AWS.

## Contents

- [Topology](#topology)
- [How the firewall gets into every path](#how-the-firewall-gets-into-every-path)
- [Four questions for every packet](#four-questions-for-every-packet)
- [Traffic flows](#traffic-flows)
- [All flows and test results](#all-flows-and-test-results)
- [Security policy](#security-policy)
- [Lessons learned](#lessons-learned)
- [Walkthrough, Terraform and repository layout](#walkthrough-terraform-and-repository-layout)

## Topology

Five VPCs hang off one Transit Gateway. The security VPC holds the firewall endpoint and the only internet exit for the
workloads. The firewall itself runs in Palo Alto's managed service, outside the VPCs; AWS sends traffic to it through a
Gateway Load Balancer endpoint.

| VPC | CIDR | Role | Prefix list (acts as the zone) | Internet gateway |
|---|---|---|---|---|
| sec-vpc | 10.0.0.0/16 | Security hub: firewall endpoint, NAT gateway | (none) | Yes, for egress |
| inbound-vpc | 10.3.0.0/16 | Public entry: Application Load Balancer | INBOUND-VPC | Yes, for the ALB |
| web-vpc | 10.1.0.0/16 | Web tier: web-01 10.1.1.10 | WEB-VPC | **No** |
| app-vpc | 10.2.0.0/16 | App and database: app-01 10.2.1.10, db-01 10.2.2.10 | APP-VPC | **No** |
| local-vpc | 172.16.0.0/16 | Simulated on-prem: strongSwan box vpn-gw | LOCAL | Yes, for the IPsec peer |

Cloud NGFW has no zones. Prefix lists (plus `INTERNAL` = 10.0.0.0/8 and 172.16.0.0/16) do the same job in the rules.

## How the firewall gets into every path

Routing alone puts the firewall in the middle. A spoke can only reach the security VPC, and only the security VPC knows the
way back to each spoke.

| Route table | Associated with | Routes |
|---|---|---|
| TGW rt-spokes | att-inbound, att-web, att-app, att-vpn | 0.0.0.0/0 → att-sec |
| TGW rt-security | att-sec | 10.1/16, 10.2/16, 10.3/16 propagated; 172.16.0.0/16 static → att-vpn |
| rt-sec-tgw | sec-tgw subnet | 0.0.0.0/0 → ngfw-endpoint |
| rt-sec-fw | sec-fw subnet | 10.0.0.0/8 and 172.16.0.0/16 → TGW; 0.0.0.0/0 → nat-sec |
| rt-sec-nat | sec-nat subnet | 0.0.0.0/0 → internet gateway; 10.1/16 and 10.2/16 → ngfw-endpoint |
| rt-web, rt-app | workload subnets | 0.0.0.0/0 → TGW |
| rt-inbound-pub | ALB subnets | 0.0.0.0/0 → internet gateway; 10.1.0.0/16 → TGW |

Appliance mode on att-sec keeps both directions of a flow on the same firewall endpoint.

## Four questions for every packet

Every flow below answers the same four questions. On a classic firewall, the firewall answers all four. In this design,
AWS answers the first three and the Cloud NGFW answers the last one.

| Question | Who answers it here |
|---|---|
| Where from? | The source IP, matched against a prefix list (there are no zones) |
| Where to? | VPC and Transit Gateway route tables: they steer the packet to the firewall and on to its destination |
| Translate? | Not the firewall: the NAT gateway for outbound, the ALB (a proxy) for inbound |
| Allowed? | The Cloud NGFW rulestack: first match by priority, then the security profiles |

## Traffic flows

Each diagram reads left to right. Numbers match the steps under it.

### Flow A · Internet to web-01 (Test 1)

![Flow A](diagrams/flows/flow-a-internet-to-web.png)

1. The browser opens the ALB's DNS name. The packet enters inbound-vpc through its internet gateway and reaches alb-web.
2. The ALB is a proxy: it opens a new TCP connection from its own private IP (10.3.1.201 here) to 10.1.1.10:80.
   rt-inbound-pub sends 10.1.0.0/16 to the TGW.
3. att-inbound is associated with rt-spokes: 0.0.0.0/0 → att-sec. rt-sec-tgw sends it to ngfw-endpoint.
4. The firewall: source 10.3.1.201 (INBOUND-VPC), destination 10.1.1.10 (WEB-01), no NAT, **rule 10 inbound-web: allow**.
5. rt-sec-fw sends 10.0.0.0/8 back to the TGW; rt-security has 10.1.0.0/16 → att-web → web-01.
6. The reply matches the same session and returns the same way.

The firewall logs the ALB's address, not the client's. The client's IP travels in the `X-Forwarded-For` header.

### Flow B · app-01 to the internet (Test 7)

![Flow B](diagrams/flows/flow-b-app-to-internet.png)

1. app-01 runs `curl -I http://example.com`. rt-app sends 0.0.0.0/0 to the TGW (app-vpc has no internet gateway).
2. rt-spokes → att-sec → ngfw-endpoint.
3. The firewall: source 10.2.1.10 (APP-VPC), a public destination (not in INTERNAL), no NAT here, **rule 40
   spokes-to-internet: allow**, with URL filtering and the other profiles.
4. rt-sec-fw sends 0.0.0.0/0 to nat-sec.
5. nat-sec translates 10.2.1.10 to its Elastic IP and sends the packet out through the internet gateway.
6. The reply is translated back, and rt-sec-nat sends 10.2.0.0/16 to ngfw-endpoint, so it crosses the firewall again in the
   same session.

The firewall sits before the NAT, so its log shows the real private IP.

### Flow C · Malware URL blocked (Test 8)

![Flow C](diagrams/flows/flow-c-malware-url.png)

1. app-01 runs `curl http://urlfiltering.paloaltonetworks.com/test-malware`. Same path as Flow B.
2. Rule 40 allows the TCP handshake; the SYN goes out through the NAT gateway to the server.
3. The HTTP GET arrives. URL Filtering (BestPractice) puts the URL in category **malware** and blocks it.
4. The firewall answers app-01 itself with `HTTP 503 Web Page Blocked`. The GET never reaches the server.

URL Filtering is off by default in a Cloud NGFW rulestack: before it was switched on, this test was not blocked.

### Flow D · web-01 to app-01, east-west (Test 2)

![Flow D](diagrams/flows/flow-d-web-to-app.png)

1. web-01 runs `curl http://10.2.1.10`. rt-web sends 0.0.0.0/0 to the TGW.
2. rt-spokes → att-sec → ngfw-endpoint. There is no direct spoke-to-spoke route anywhere.
3. The firewall: source 10.1.1.10 (WEB-VPC), destination 10.2.1.10 (APP-01), no NAT, **rule 20 web-to-app: allow**.
4. rt-sec-fw → TGW; rt-security 10.2.0.0/16 → att-app → app-01. app-sg allows TCP 80 from 10.1.0.0/16.
5. The reply returns through the firewall in the same session.

### Flow E · web-01 to db-01, denied (Test 3)

![Flow E](diagrams/flows/flow-e-web-to-db-denied.png)

1. web-01 runs `curl --max-time 5 http://10.2.2.10:5432`. Same path as Flow D.
2. Rules 10, 20 and 30 don't match. **Rule 35 block-internal** (any → INTERNAL) does.
3. DenySilent drops the SYN without a reset; curl times out. The log shows `block-internal`, action `drop`, app
   `not-applicable`, one packet sent, nothing back.

Without rule 35, rule 40's destination *any* matched this packet and the firewall **allowed** it; only db-sg stopped it.
The test still timed out, for the wrong reason. The log showed the gap, not the test result.

### Flow F · app-01 to db-01, same VPC (Test 4)

![Flow F](diagrams/flows/flow-f-app-to-db-same-vpc.png)

1. app-01 runs `curl http://10.2.2.10:5432`. The local route 10.2.0.0/16 is more specific than 0.0.0.0/0, so the packet
   stays inside app-vpc.
2. db-sg allows TCP 5432 from app-sg only.
3. db-01 answers. There is no firewall log for this flow, by design.

To inspect traffic inside one VPC as well, move the database to its own VPC, or route subnet to subnet through the endpoint
with more specific VPC routes.

### Flow G · On-prem to app-01 over the VPN (Test 5)

![Flow G](diagrams/flows/flow-g-onprem-to-app.png)

1. vpn-gw runs `curl http://10.2.1.10`. strongSwan's policy (172.16.0.0/16 → 10.0.0.0/8) sends it into the tunnel:
   ESP in UDP 4500, from vpn-gw's Elastic IP to tunnel 1.
2. The Transit Gateway ends the tunnel and decrypts. The inner packet 172.16.1.233 → 10.2.1.10 enters rt-spokes through
   att-vpn → att-sec → ngfw-endpoint.
3. The firewall: source 172.16.1.233 (LOCAL), destination 10.2.1.10 (APP-VPC), no NAT, **rule 30 local-to-app: allow**.
4. rt-sec-fw → TGW; rt-security 10.2.0.0/16 → att-app → app-01.
5. The reply crosses the firewall, then rt-sec-fw 172.16.0.0/16 → TGW → rt-security (static) → att-vpn, encrypted back to
   vpn-gw.

The firewall never sees the encrypted packet; it sees the decrypted traffic and identifies it by source IP.

### Flow H · EICAR download over the VPN (Test 6)

![Flow H](diagrams/flows/flow-h-eicar-reset.png)

1. vpn-gw runs `curl http://10.2.1.10/eicar.com.txt`. Same path as Flow G.
2. The request is fine: rule 30 allows it and it reaches app-01.
3. app-01 sends HTTP 200 with the EICAR test string. On the way back, Anti-Virus matches the signature.
4. Action **reset-both**: the firewall sends a TCP reset to both sides. curl gets the headers, then
   `Connection reset by peer`; the file never arrives. Threat log: EICAR, reset-both, rule local-to-app.

Allowed means inspected and allowed: the rule decides who may talk, the profiles decide what may pass.

## All flows and test results

| Flow | Test | Firewall sees | Rule and result | NAT | Result |
|---|---|---|---|---|---|
| A · internet → web-01 | 1 | 10.3.1.201 → 10.1.1.10:80 | 10 inbound-web, allow | ALB proxy, not the firewall | Pass |
| B · app-01 → internet | 7 | 10.2.1.10 → example.com:80 | 40 spokes-to-internet, allow | nat-sec, after the firewall | Pass |
| C · malware URL | 8 | 10.2.1.10 → 34.111.236.155:80 | 40 allow, then URL Filtering block | nat-sec (handshake only) | Pass |
| D · web-01 → app-01 | 2 | 10.1.1.10 → 10.2.1.10:80 | 20 web-to-app, allow | None | Pass |
| E · web-01 → db-01 | 3 | 10.1.1.10 → 10.2.2.10:5432 | 35 block-internal, drop | None | Pass |
| F · app-01 → db-01 | 4 | Nothing: not in the path | db-sg allow | None | Pass |
| G · on-prem → app-01 | 5 | 172.16.1.233 → 10.2.1.10:80 | 30 local-to-app, allow | None | Pass |
| H · EICAR over VPN | 6 | Reply 10.2.1.10:80 → 172.16.1.233 | 30 allow, then Anti-Virus reset-both | None | Pass |

Commands, outputs and log screenshots: [tests/test-results.md](tests/test-results.md).

## Security policy

| Priority | Rule | Source | Destination | Action |
|---|---|---|---|---|
| 10 | inbound-web | INBOUND-VPC (10.3.0.0/16) | WEB-01 (10.1.1.10) | Allow |
| 20 | web-to-app | WEB-VPC (10.1.0.0/16) | APP-01 (10.2.1.10) | Allow |
| 30 | local-to-app | LOCAL (172.16.0.0/16) | APP-VPC (10.2.0.0/16) | Allow |
| 35 | block-internal | any | INTERNAL (10.0.0.0/8, 172.16.0.0/16) | Deny |
| 40 | spokes-to-internet | WEB-VPC, APP-VPC | any | Allow |
| 100 | deny-all | any | any | Deny |

Security services on BestPractice: Anti-Virus, Anti-Spyware, Vulnerability Protection and URL Filtering. Logging on for
every rule. Full reference: [configs/cloud-ngfw/rulestack.md](configs/cloud-ngfw/rulestack.md).

## Lessons learned

I have deployed firewalls on-premises for years, so the policy side felt familiar. The cloud side taught me a few things
I could not have learned from a rack.

- **Without zones, "any" really means any.** On-prem, an internet rule points at the untrust zone and can never match
  traffic between internal networks. Cloud NGFW has no zones, so my first internet rule also let web-01 reach the
  database. The test still timed out, because a security group caught it, and only the firewall log showed me what was
  really going on. An `INTERNAL` prefix list and a block rule above the internet rule fixed it.
- **Routing is the cabling.** The firewall is only in the path because the route tables put it there. On my first pass
  four subnets had no route table association, and nothing complained: the traffic just took another way.
- **A managed firewall has its own homework.** Upgrading the AWS plan, onboarding the account, linking the roles,
  allowlisting the account for the endpoint, switching on URL Filtering: none of this exists on a box in a rack, and each
  step took me a little time the first time round.
- **Tearing down is part of the job.** Routes, then the endpoint, then the firewall, then the rulestack, and the
  subscription last. I learned the order from the error messages.

More detail, including every problem I hit and the fix, is in the
[walkthrough](docs/WALKTHROUGH.md#18-troubleshooting-and-lessons-learned).

## Walkthrough, Terraform and repository layout

- **[docs/WALKTHROUGH.md](docs/WALKTHROUGH.md):** the console build step by step, with screenshots and console paths.
- **[terraform/](terraform/README.md):** the same lab as code; `terraform apply` builds about 110 resources and
  `terraform destroy` removes them in dependency order.

```
.
├── README.md
├── docs/
│   └── WALKTHROUGH.md            step-by-step console build
├── diagrams/
│   ├── topology.png              full lab topology
│   └── flows/                    the eight traffic-flow diagrams (SVG and PNG)
├── configs/
│   ├── cloud-ngfw/rulestack.md   prefix lists, rules, security services, firewall settings
│   ├── cloudwatch/queries.md     Log Analytics queries for the firewall logs
│   ├── strongswan/               ipsec.conf template, ipsec.secrets example, commands
│   └── user-data/                web-01, app-01, db-01 start-up scripts
├── terraform/
│   ├── 00-bootstrap/             IAM role for the Cloud NGFW API
│   └── lab/                      the whole lab as code
├── tests/
│   └── test-results.md           all 8 tests with commands, results and evidence
└── screenshots/                  65 console and terminal screenshots, numbered in build order
```

## Cost

The whole lab cost **US$6.44** in AWS usage over about three days of building and testing (AWS Cost Explorer), mostly
Transit Gateway attachments, the VPN connection, the NAT gateway and public IPv4 addresses. Account credits covered all of
it. Cloud NGFW ran on its 30-day free trial. Everything was deleted afterwards.

## Lab vs production

The lab uses one AZ, one VPN tunnel with static routing, applications set to *any*, no decryption and a local rulestack.
A production build would add endpoints in two or three AZs, Direct Connect with BGP and VPN backup, App-ID-specific rules,
decryption, central management (Panorama or Strata Cloud Manager), Terraform with code review, and a SIEM.

## Author

Built by Tanuraj Saha.
