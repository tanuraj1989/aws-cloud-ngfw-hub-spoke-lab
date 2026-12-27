# CloudWatch Logs queries for Cloud NGFW logs

Cloud NGFW writes Traffic and Threat logs as JSON into the log group `PaloAltoCloudNGFW`.
Open **CloudWatch → Logs → Log Analytics** (Logs Insights in older consoles), pick the log group, set the time range, then run a query.

In the new Log Analytics editor the first line is filled in for you, for example:

```
SOURCE "arn:aws:logs:eu-north-1:<account-id>:log-group:PaloAltoCloudNGFW" START=-1h END=0s |
```

Add the query lines below it. Useful fields: `src_ip`, `dst_ip`, `dport`, `proto`, `app`, `rule`, `action`,
`bytes_sent`, `bytes_recv`, `pkts_sent`, `session_end_reason`, `sessionid`.

## Latest flows

```
fields @timestamp, src_ip, dst_ip, dport, app, rule, action
| sort @timestamp desc
| limit 50
```

## One host's traffic

```
fields @timestamp, src_ip, dst_ip, dport, app, rule, action
| filter src_ip = "10.1.1.10" or dst_ip = "10.1.1.10"
| sort @timestamp desc
```

## Hit count per rule

There is no hit-count column in the Cloud NGFW rule list, so count the logs instead:

```
stats count(*) as hits by rule, action
| sort hits desc
```

## Everything that was not allowed

```
fields @timestamp, src_ip, dst_ip, dport, app, rule, action
| filter action != "allow"
| sort @timestamp desc
```

## East-west: web-01 to the app VPC

```
fields @timestamp, src_ip, dst_ip, dport, app, rule, action, pkts_sent, bytes_recv
| filter src_ip = "10.1.1.10" and dst_ip like /10.2./
| sort @timestamp desc
```

## EICAR / threat events

```
fields @timestamp, @message
| filter @message like /(?i)eicar/
| sort @timestamp desc
```

## Why a session ended

```
fields @timestamp, src_ip, dst_ip, rule, action, session_end_reason
| filter action = "reset-both"
| sort @timestamp desc
```

## Reading the `app` field

| Value | Meaning |
|---|---|
| `web-browsing`, `ssl`, ... | App-ID identified the application |
| `incomplete` | The session never carried enough data to identify (for example, the TCP handshake did not finish because a security group dropped the SYN behind the firewall) |
| `not-applicable` | The firewall dropped the session on the rule before App-ID ran (for example, `block-internal` deny) |
