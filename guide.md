# Next check | Where does the TLS connection stall?

Open two SSH windows and the Druid Console. Use the same two SSH windows throughout. No restarts, configuration edits or packet captures. This check records socket statistics only.

## 1. Historical window — 10.190.224.101

Check the hostname before continuing. Expect Historical 10, **not** fcproddruidbroker1.

```bash
hostname -s && date -u && systemctl show druid-historical.service -p ActiveState -p MainPID
```

If the correct host is inactive, stop and report that result. Otherwise start this 60-second check. It prints only connections to Broker 1 with a nonempty queue or retransmission activity. Switch immediately to the Broker window.

```bash
date -u; for i in {1..60}; do ss -ntOi 'sport = :8284 and dst 10.190.224.86' | awk -v t="$(date -u +%T)" 'NR>1 && ($2+0>0 || $3+0>0 || /retrans:|bytes_retrans:/) {print t,$0}'; sleep 1; done; date -u
```

## 2. Broker window — 10.190.224.86

Start this check on **fcproddruidbroker1**. It includes both recent failure targets, .100 and .101. Leave it running.

```bash
date -u; for i in {1..60}; do ss -ntOi 'dport = :8284' | awk -v t="$(date -u +%T)" 'NR>1 && $5 ~ /10[.]190[.]224[.]10[01]:8284$/ && ($2+0>0 || $3+0>0 || /retrans:|bytes_retrans:/) {print t,$0}'; sleep 1; done; date -u
```

## 3. Console — while both checks run

Run once. If successful, retry once after 10 seconds. Record the UTC time and error host or success. Do not share financial rows.

```sql
SELECT * FROM "PRODUCT_WISE" LIMIT 10
```

## 4. Broker window — after the timer finishes

Get the latest timestamped errors. Match only those inside this check. The Broker timestamps previously used IST, which is UTC plus 5 hours 30 minutes.

```bash
grep -E 'QueryLifecycle.*Faulty channel in resource pool' /media/production-setup/apache-druid-34.0.0/log/broker.log | tail -n 5 | cut -c 1-400
```

**Stop here.** Put the console outcome, last five errors and the two timestamped socket outputs in sms. If verbose, keep the lines around the failure, including both ports. If only dates print, say so. If ss rejects an option, include its error.

- A rising retransmission count on the same connection during a failure warrants network investigation. A single old count is inconclusive.
- A persistent receive queue on .101 means data is waiting for that process to read. Check the Historical JVM and worker threads next.
- If only .100 fails, the .101 window cannot explain it. Report the host so the next check follows that peer.
- Empty output cannot exclude a short-lived connection or an application stall. Do not change TLS settings based on silence.
