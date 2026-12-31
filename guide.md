# Next check | Broker 1 only

Use **fcproddruidbroker1 (10.190.224.86)**. No Historical login or configuration change. Keep the Druid Console open. Use one Bash window and copy one box at a time.

## 1. Confirm the Broker process

```bash
hostname -s && systemctl show druid-broker.service -p ActiveState -p MainPID -p ExecMainStartTimestamp
```

Continue only on fcproddruidbroker1 with an active unit and a nonzero Java PID.

## 2. Start a 60-second sample

Paste the line once. Leave it running. It shows the time, TCP counters before and after, and JVM garbage collection totals every two seconds. If jstat is missing or access is denied, paste the error and continue to step 3.

```bash
pid=$(systemctl show druid-broker.service -p MainPID --value); date -u; nstat -az TcpRetransSegs TcpExtTCPTimeouts TcpEstabResets; jstat -gcutil -t "$pid" 2000 31; date -u; nstat -az TcpRetransSegs TcpExtTCPTimeouts TcpEstabResets
```

**While the sample runs**, use the Console once. If a normal request is already failing, use that event instead. Record the time, outcome and query ID only. Do not share returned rows.

```sql
SELECT * FROM "PRODUCT_WISE" LIMIT 10
```

## 3. After the sample, return to the Broker shell

This prints recent matching events without SQL request bodies. Compare timestamps with the sample. Broker log lines previously used IST, 5 hours 30 minutes ahead of UTC.

```bash
tail -n 6000 /media/production-setup/apache-druid-34.0.0/log/broker.log | grep -E 'Failed to handshake|Handshake did not complete|Faulty channel in resource pool|PKIX|Connection reset|Connection refused' | grep -vE 'LoggingRequestLogger|[{"].*query' | cut -c 1-350 | tail -n 25
```

Check the current CPU, memory and I/O situation. Ignore the first vmstat data row because it averages activity since boot.

```bash
vmstat 1 5
```

**Stop here.** Put the three shell steps and the console outcome in sms. Redact any secrets. If there is no matching event, say so.

A large jump in GCT or FGCT during the failure warrants checking JVM pause logs. TCP counter increases cover the entire host, so they need peer-specific confirmation. A clean sample outside an incident cannot exclude an intermittent fault. Leave TLS, timeouts and pool sizes unchanged for now.
