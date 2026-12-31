# Broker 1 | Check how the three sampled queries ended

On **fcproddruidbroker1**, paste this one line. It reads the existing Broker log for the three SQL IDs from the snapshots. No query replay, JVM attach or restart.

```bash
awk '/^[0-9][0-9][0-9][0-9]-/ {id=""; if(match($0,/43c3c74a-1a8e-4a6c-987a-4c77b5072b05|3a12df38-20f5-4ef2-93fd-6ab7f40bf02a|76e56a5e-8038-4bd2-a341-5df0d6869b59/)){id=substr($0,RSTART,RLENGTH); t=$1}} id!="" && /LoggingRequestLogger|QueryLifecycle|Failed to handshake|Handshake did not complete|Faulty channel/ {line=$0; out=""; while(match(line,/"sqlQuery\/(time|planningTimeMs)" *: *[0-9]+|"success" *: *(true|false)|10[.]190[.]224[.][0-9]+:8284|Faulty channel|Failed to handshake|Handshake did not complete within [0-9]+ms/)){out=out " " substr(line,RSTART,RLENGTH); line=substr(line,RSTART+RLENGTH)} if(out!=""){print t,id,out; n++}} END{print "Matched lines:",n+0}' /media/production-setup/apache-druid-34.0.0/log/broker.log
```

Put the short output in sms. If it says zero matches, report that. The current log may have rotated.

- **success=true** means the query completed despite the wait. Check sqlQuery/time in milliseconds.
- **success=false** plus a handshake timeout for that ID ties the wait to a failed connection. Keep the peer address.
- A missing result or a channel warning alone cannot establish a TLS timeout for that query.

Stop here. Keep production settings unchanged.
