# Broker is listening | Validate data before reopening traffic

**No restart or edits.** The temporary startup override is active. The Broker still reported a metadata refresh failure at 17:33:06 IST. Keep affected reports paused until verified.

## 1. Druid Console — run one box at a time

```sql
SELECT 1
```

If this fails, stop and report the error. Otherwise check schema discovery.

```sql
SELECT "TABLE_NAME" FROM INFORMATION_SCHEMA.TABLES WHERE "TABLE_SCHEMA" = 'druid' AND "TABLE_NAME" = 'PRODUCT_WISE'
```

If no row appears, skip the next SQL and go to step 3. Otherwise run this limited data check.

```sql
SELECT * FROM "PRODUCT_WISE" LIMIT 10
```

## 2. Check business results only if step 1 passes

Use a known populated date and compare a Dashboard total and an Analytics drill-down with a trusted report. Repeat after one minute. Record elapsed time, missing codes and any errors. HTTP 200 alone is insufficient. Keep other unverified datasets, particularly GLIF, separate.

## 3. Broker 1 — check for newer failures

```bash
date -Is; tail -n 10000 /media/production-setup/apache-druid-34.0.0/log/broker.log | awk '/^[0-9][0-9][0-9][0-9]-/ {t=substr($0,1,23)} t>"2026-12-31T17:33:06,048" && /Metadata refresh failed|Failed to handshake|Handshake did not complete|QueryLifecycle.*Faulty channel/ {print t,substr($0,1,350)}' | tail -n 12
```

Return only pass/fail, row counts, timings and sanitized errors in sms. No financial rows. If failures continue, keep affected routes paused and notify the incident owner. If repeated checks pass and no new errors appear, coordinate monitored resumption with the incident owner. Leave the temporary override in place during investigation. Recovery and rollback instructions remain in Git history at commit 117b63d.
