# Test results

All eight tests passed. Firewall evidence comes from the `PaloAltoCloudNGFW` log group (see [queries](../configs/cloudwatch/queries.md)).

| # | Flow | Run on | Command | Result | Firewall evidence | Screenshot |
|---|---|---|---|---|---|---|
| 1 | Internet → web-01 | Laptop browser | `http://<alb-web DNS name>` | "Web tier" page | Traffic log, rule `inbound-web`, source = ALB node in 10.3.x.x | [49](../screenshots/49-test1-web-tier.png), [51](../screenshots/51-cloudwatch-traffic-logs.png) |
| 2 | web-01 → app-01 (east-west) | web-01 | `curl http://10.2.1.10` | "Backend API" | Traffic log, rule `web-to-app` | not captured |
| 3 | web-01 → db-01 (must fail) | web-01 | `curl --max-time 5 http://10.2.2.10:5432` | Timeout | Traffic log, rule `block-internal`, action `drop`, app `not-applicable`, 1 packet sent, 0 bytes back | [63](../screenshots/63-test3-web-to-db-timeout.png), [64](../screenshots/64-block-internal-drop-log.png) |
| 4 | app-01 → db-01 (same VPC) | app-01 | `curl http://10.2.2.10:5432` | "simulated database listener" | None: the flow never leaves app-vpc, so only the security group decides | not captured |
| 5 | On-prem → app-01 over VPN | vpn-gw | `curl http://10.2.1.10` | "Backend API" | Traffic log, rule `local-to-app`, source 172.16.1.233 | [60](../screenshots/60-test5-6-vpn-and-eicar.png) |
| 6 | EICAR download over VPN | vpn-gw | `curl http://10.2.1.10/eicar.com.txt` | HTTP 200 headers, then `Connection reset by peer`, no file | Threat log, EICAR signature, action `reset-both`, rule `local-to-app` | [60](../screenshots/60-test5-6-vpn-and-eicar.png), [61](../screenshots/61-eicar-threat-log.png), [62](../screenshots/62-eicar-threat-log-detail.png) |
| 7 | app-01 → internet | app-01 | `curl -I http://example.com` | `HTTP/1.1 200 OK` (CDN edge in Stockholm, `CF-RAY ...-ARN`) | Traffic log, rule `spokes-to-internet`, then source NAT on `nat-sec` | not captured |
| 8 | app-01 → malware URL | app-01 | `curl -v --max-time 10 http://urlfiltering.paloaltonetworks.com/test-malware` | `HTTP/1.1 503`, "Web Page Blocked", Category: malware | URL Filtering (BestPractice) block page | output below |

## Test 3 before and after the fix

| | Before rule 35 | After rule 35 |
|---|---|---|
| Matching rule | `spokes-to-internet` (destination any) | `block-internal` |
| Firewall action | allow | drop |
| `app` field | `incomplete` (SYN reached db-01's security group and was dropped there) | `not-applicable` (dropped by the firewall before App-ID) |
| What stopped it | Only the `db-sg` security group | The firewall |

## Test 8 output (trimmed)

```
[ec2-user@ip-10-2-1-10 ~]$ curl -v --max-time 10 http://urlfiltering.paloaltonetworks.com/test-malware
* Established connection to urlfiltering.paloaltonetworks.com (34.111.236.155 port 80) from 10.2.1.10 port 32810
> GET /test-malware HTTP/1.1
> Host: urlfiltering.paloaltonetworks.com
< HTTP/1.1 503 Service Unavailable
< Content-Type: text/html; charset=UTF-8
...
    <title>Web Page Blocked</title>
...
        <p><b>User:</b> 10.2.1.10</p>
        <p><b>URL:</b> urlfiltering.paloaltonetworks.com/test-malware</p>
        <p><b>Category:</b> malware</p>
```

Before URL Filtering was switched on in the rulestack's Security Services, the same request was not blocked. URL Filtering is
not enabled by default.

## Hit counts (one-hour window)

From `stats count(*) as hits by rule, action` ([65](../screenshots/65-hit-counts.png)):

| Rule | Action | Hits |
|---|---|---|
| inbound-web | allow | 744 |
| block-internal | drop | 223 |
| inbound-web | reset-both | 35 |
| spokes-to-internet | allow | 20 |

Most `inbound-web` hits are ALB health checks. The 35 `reset-both` sessions came from one ALB node (10.3.1.201) within about
two minutes, during a rulestack commit. Their cause was not confirmed (check `session_end_reason`), so they are not counted as
blocked attacks.
