# Next check | Broker 1 only

Use **fcproddruidbroker1 (10.190.224.86)**. Keep the Druid Console open. No Historical login, restart or configuration changes.

## 1. Recover the causes for the two failures already seen

Paste this box into Bash. It prints only the matching query warnings and their nested errors. The targets were .98 at 16:32:07 IST and .97 at 16:32:33 IST.

```bash
awk '/^[0-9][0-9][0-9][0-9]-/ {show=($0 ~ /QueryLifecycle/ && $0 ~ /cac89425-6357-4c43-b877-73856f533d03|231e9eb3-f45a-43bc-b4ac-db87c376a172/)} show && /QueryLifecycle|Caused by:/ {print substr($0,1,420)}' /media/production-setup/apache-druid-34.0.0/log/broker.log
```

If empty, the log may have rotated. Report that and continue.

## 2. Watch all five peers for one minute

Start this on Broker 1. The first column is UTC. Each TCP state and queue is visible even when both queues are zero. Keep the window open.

```bash
for i in {1..60}; do date -u +%T; ss -ntOi 'dport = :8284' | awk '/10[.]190[.]224[.](97|98|99|100|101):8284/ {printf "%s recv=%s send=%s %s -> %s",$1,$2,$3,$4,$5; for(j=6;j<=NF;j++) if($j ~ /^(retrans:|bytes_retrans:|rto:|lastsnd:|lastrcv:)/) printf " %s",$j; print ""}'; sleep 1; done
```

**Within the first 5 seconds**, run this once in Druid Console. If it succeeds, retry just once after 10 seconds. Note the host and time if it fails. Do not copy business data.

```sql
SELECT * FROM "PRODUCT_WISE" LIMIT 10
```

## 3. After the minute ends, run on Broker 1

```bash
grep -E 'QueryLifecycle.*Faulty channel in resource pool' /media/production-setup/apache-druid-34.0.0/log/broker.log | tail -n 3 | cut -c 1-400
```

**Stop here.** In sms include step 1, the console outcome, the first and last UTC timestamps, and step 3. For a failure within the window, include socket lines for the reported peer from the preceding 15 seconds. Broker logs use IST, 5 hours 30 minutes ahead of UTC. If only times appear, say so.

Compare the same local port across seconds. Increasing retransmissions or a persistent send queue warrants checking delivery to that peer. Empty queues alone cannot establish TLS success.
