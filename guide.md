# Live query failure | Broker 1 only

**Open the Console first.** On fcproddruidbroker1 (.86), run the next box once in an authorized diagnostic session. No service changes. Leave it running for 60 seconds. If tcpdump is missing or capture is restricted, stop and report the message. Do not install anything.

```bash
TZ=UTC timeout 60s tcpdump -i any -p -nn -tttt -S -l -s 128 'tcp and host 10.190.224.86 and port 8284 and (host 10.190.224.97 or host 10.190.224.98 or host 10.190.224.99 or host 10.190.224.100 or host 10.190.224.101)' | awk '/Flags \[/ {for(i=3;i<=NF;i++) if($i==">"){a=$(i-1); b=$(i+1); sub(/:$/,"",b); k=(a ~ /[.]8284$/ ? b : a); if($(i+3)=="[S],") seen[k]=1; if(seen[k] && ++n[k]<=18){printf "%s %s %s > %s %s",$1,$2,a,b,$(i+3); for(j=i+4;j<NF;j++) if($j=="seq" || $j=="ack" || $j=="length") printf " %s %s",$j,$(j+1); print ""; fflush()} break}}'
```

**Immediately after “listening on” appears**, run this in Druid Console. If it succeeds, repeat once after 10 seconds. Record the error host or success. Do not share result rows.

```sql
SELECT * FROM "PRODUCT_WISE" LIMIT 10
```

**When the terminal returns**, paste this line on Broker 1.

```bash
grep -E 'QueryLifecycle.*Faulty channel in resource pool' /media/production-setup/apache-druid-34.0.0/log/broker.log | tail -n 3 | cut -c 1-400
```

**Stop here.** In sms include the console outcome, timing lines for the failed peer only, capture counters and the three warnings. If empty, report that. The command prints up to 18 TCP summaries per newly observed Broker port, without payloads or a capture file. Times are UTC. Broker log timestamps previously used IST (UTC + 5:30).

We need to see whether TCP connects, whether the Broker sends bytes and whether the Historical replies before the 10-second deadline. A TCP acknowledgement alone cannot establish TLS success. No new connection in the sample is inconclusive.

Keep the GLIF storage investigation separate. Preserve /tmp and all segment caches. Leave the sole Broker running.
