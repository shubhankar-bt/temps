# Broker 1 | Identify the cause of the 17:42:14 native failure

Run this once on **fcproddruidbroker1**. It reads the existing log. No query replay or restart.

```bash
awk '/^[0-9][0-9][0-9][0-9]-/ {t=$1; exact=index($0,"8d047c28-8300-4a06-8aab-95c2d63cd500"); near=(t>="2026-12-31T17:42:03" && t<"2026-12-31T17:42:16")} (exact || near) && !/LoggingRequestLogger/ {s=$0; out=""; while(match(s,/10[.]190[.]224[.][0-9]+:8284|Faulty channel|Failed to handshake|Handshake did not complete within [0-9]+ms|SSLHandshakeException|ConnectTimeoutException|Connection refused|Connection reset|PKIX/)){out=out " " substr(s,RSTART,RLENGTH); s=substr(s,RSTART+RLENGTH)} if(out!=""){print (exact?"ID":"TIME ONLY"),t,FNR,out; if(exact)n++}} END{print "ID-linked error lines:",n+0}' /media/production-setup/apache-druid-34.0.0/log/broker.log
```

Return the short output in sms. **ID** means the error belongs to a log entry containing the native query ID. **TIME ONLY** means another entry in the same window and cannot establish the cause by itself.

If no ID-linked cause appears, stop this log search. Give the Druid incident owner the query ID 8d047c28-8300-4a06-8aab-95c2d63cd500, endpoint .97:8284 from the Console, and 31 Dec 2026 12:12:03–12:12:16 UTC for correlation with existing Historical and network telemetry. Keep affected reports paused. Do not change TLS or restart the sole Broker.
