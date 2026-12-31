# Next check | Broker 1 during a slow query

Use **fcproddruidbroker1 (.86)** and the Druid Console. Leave TLS and thread counts unchanged. No restart.

## 1. Confirm the diagnostic tool is available

Run in Bash as the authorized service operator. Keep the same shell open.

```bash
pid=$(systemctl show druid-broker.service -p MainPID --value); tool=/media/production-setup/java_home/bin/jcmd; hostname -s; ps -p "$pid" -o user,pid,comm; test -x "$tool" && echo 'jcmd available' || echo 'jcmd missing'
```

Continue only if this is Broker 1, the PID belongs to Java and jcmd is available. If JVM attach is restricted, stop and report it. A thread snapshot can briefly pause Java. Use only during an approved diagnostic window.

## 2. Prepare the query and the command

Paste this query in Console. Have the next terminal command ready before pressing Run.

```sql
SELECT * FROM "PRODUCT_WISE" LIMIT 10
```

If the query is still waiting after **three seconds**, run this once. It collects two filtered snapshots three seconds apart. It does not save full thread dumps. If the query is fast, wait for the next naturally slow request instead.

```bash
for n in 1 2; do date -u; "$tool" "$pid" Thread.print | awk 'BEGIN{RS="";FS="\n"} /org[.]jboss[.]netty|sun[.]security[.]ssl|io[.]netty|NettyHttpClient|ChannelResourceFactory/ {count++; if($0 ~ /SslHandler|SSLEngine|sun[.]security[.]ssl|ChannelResourceFactory|NettyHttpClient|Thread.State: BLOCKED/ && ++shown<=8){for(i=1;i<=NF && i<=14;i++) print $i; print ""}} END{print "Network stacks:",count+0,"Selected:",shown+0}'; if [ "$n" = 1 ]; then sleep 3; fi; done
```

## 3. Match the failure

```bash
grep 'QueryLifecycle.*Faulty channel in resource pool' /media/production-setup/apache-druid-34.0.0/log/broker.log | tail -n 2 | cut -c 1-400
```

Return the two filtered snapshots, the warnings and the Console outcome in sms. Remove sensitive values and omit SQL rows. Snapshot times are UTC. Broker log times are IST, UTC plus 5 hours 30 minutes.

Repeated blocked stacks can point to a shared lock or stalled worker. A waiting query thread alone is inconclusive. Zero selected stacks can also mean an asynchronous wait. Do not change protocol or pool size based on that alone.
