# Next step | Verify the real application route

Broker 2 served the marked scan in 59 ms. Both Brokers are registered. Keep both running and leave TLS and routing unchanged during this check.

## 1. Use a controlled Dashboard and Analytics session

Through the normal application route, choose a known populated report date and authorized filters with independently verified totals. Record the start time in IST. Run one Dashboard load and one Analytics drill-down. Compare totals and expected codes. Repeat after one minute. If a request fails, record its time and stop. Avoid clearing caches. Note any cache hits.

## 2. Run this same read-only command on both .86 and .87

Run promptly after the checks. It shows the latest PRODUCT_WISE request times, outcomes and durations without printing SQL or financial rows. Ignore events before your start time, including the original 18:02:06 test. Match request IDs when available. Timestamps alone may be ambiguous under load.

```bash
hostname -s; date -Is; tail -n 30000 /media/production-setup/apache-druid-34.0.0/log/broker.log | awk '/LoggingRequestLogger/ && /PRODUCT_WISE/ && !/broker2_check_1759/ {t=$1; out=""; while(match($0,/"(success|sqlQuery\/time|query\/time|sqlQueryId|queryId)"[[:space:]]*:[[:space:]]*(true|false|[0-9]+|"[a-zA-Z0-9_-]+")|Faulty channel|Object .*not found/)){v=substr($0,RSTART,RLENGTH); if(v ~ /^Object /) v="object missing"; out=out " " v; $0=substr($0,RSTART+RLENGTH)} print t,out}' | tail -n 10
```

## 3. Report the outcome

Return both host outputs, test times, response durations and whether totals matched in sms. No financial values, payloads or credentials.

- If .86 fails while equivalent .87 requests consistently succeed, ask the routing owner to assess .87 capacity and a reversible drain of .86. Do not stop either process.
- If both fail, keep affected reports paused and preserve the failing query IDs.
- If no matching request appears, the test may have used a cache or another route. Do not infer Broker health.
- Resume only validated reports under monitoring with the incident owner. One successful scan does not validate every datasource.
