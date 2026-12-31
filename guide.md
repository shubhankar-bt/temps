# Broker 1 | Identify the native request without replaying it

On **fcproddruidbroker1**, paste this one line. It checks the active request log for PRODUCT_WISE native scans after the restart, skipping background schema warnings. It prints only selected fields.

```bash
awk '/^[0-9][0-9][0-9][0-9]-/ && $1 >= "2026-12-31T17:32:41" && /LoggingRequestLogger/ && /PRODUCT_WISE/ && /"queryType"[[:space:]]*:[[:space:]]*"scan"/ {t=$1; n++; s=$0; out=""; while(match(s,/"(queryId|id|success|query\/time)"[[:space:]]*:[[:space:]]*("[A-Za-z0-9_-]+"|true|false|[0-9]+)|10[.]190[.]224[.][0-9]+:8284|Faulty channel|Handshake did not complete within [0-9]+ms/)){out=out " " substr(s,RSTART,RLENGTH);s=substr(s,RSTART+RLENGTH)} print t,out} END{print "Native scan records:",n+0}' /media/production-setup/apache-druid-34.0.0/log/broker.log | tail -n 6
```

If the failed scan is listed, return its timestamp, ID, elapsed time and error fields in sms. If the count is zero or the ID is missing, report that and the approximate Console run time in IST. If the original browser request is still in the Network panel, include only its X-Druid-Query-Id response header if present. Do not send request headers, cookies, payloads or a HAR file.

Zero matches can mean the request logger omitted the scan. It does not establish success. Keep affected reports paused. No restart, new query or configuration change.
