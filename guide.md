# Broker 1 | Identify the native scan failure on .97

No restart or configuration edit. Keep affected reports paused. The native error names .97 but does not give the underlying cause.

## 1. On fcproddruidbroker1 run this once

```bash
awk '/^[0-9][0-9][0-9][0-9]-/ {t=$1; hit=0} /QueryLifecycle.*Faulty channel.*10[.]190[.]224[.]97:8284/ {hit=1; n++; print t,substr($0,1,400)} hit && /Caused by:.*(Failed to handshake|Handshake did not complete|SSLException|ConnectException|TimeoutException|Connection reset|ClosedChannel|PKIX)/ {print t,substr($0,1,240)} END{print "Matching warnings:",n+0}' /media/production-setup/apache-druid-34.0.0/log/broker.log | tail -n 16
```

Match the query ID and time against the failed Console run if available. Broker timestamps are IST. A DruidSchema-Cache warning may belong to a background request. Do not attribute an earlier warning to this scan. If you can identify the scan and its cause, return those lines in sms and stop.

## 2. Only if the match is unclear

In Console → Query → Auto, run this once with a unique query ID. Do not reuse the ID for another run.

```json
{"queryType":"scan","dataSource":"PRODUCT_WISE","intervals":["2026-03-31T00:00:00Z/2026-04-01T00:00:00Z"],"columns":["__time"],"resultFormat":"list","limit":1,"context":{"queryId":"fincore-check-20261231-97-a1","timeout":15000,"useCache":false,"populateCache":false}}
```

On Broker 1, retrieve only the error details for that ID.

```bash
awk '/^[0-9][0-9][0-9][0-9]-/ {hit=($0 ~ /fincore-check-20261231-97-a1/ && $0 ~ /QueryLifecycle/)} hit && /QueryLifecycle|Caused by:/ {print substr($0,1,400)}' /media/production-setup/apache-druid-34.0.0/log/broker.log | tail -n 15
```

Return only success or error, time, host and matching cause lines. If no lines appear, say so. A different peer on repeat is possible. Do not send financial rows or credentials.
