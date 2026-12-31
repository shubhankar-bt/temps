# Console only | Is PRODUCT_WISE visible and readable?

Keep affected reports paused. No restarts, config changes or re-ingestion. Use the same authorized Console session that returned “Object not found”. Run each box separately.

## 1. SQL — check the Broker’s current segment inventory

```sql
SELECT COUNT(*) AS active_count,
       COALESCE(SUM("is_available"), 0) AS available_count,
       COALESCE(SUM(CASE WHEN "is_available" = 1
         AND "start" < '2026-04-01T00:00:00.000Z'
         AND "end" > '2026-03-31T00:00:00.000Z'
         THEN 1 ELSE 0 END), 0) AS march31_available
FROM sys.segments
WHERE "datasource" = 'PRODUCT_WISE' AND "is_active" = 1
```

Previously 264 segments were active and available. If zero or fewer are available, record both counts and check Coordinator load queues and datasource permissions before assuming data loss.

## 2. SQL — check the SQL catalog

```sql
SELECT "TABLE_SCHEMA", "TABLE_NAME"
FROM INFORMATION_SCHEMA.TABLES
WHERE UPPER("TABLE_NAME") = 'PRODUCT_WISE'
```

Record the exact schema and case or “zero rows”. If either SQL check fails, include its error.

## 3. Native JSON — only if march31_available is positive

In a new Console Workbench tab use Auto / native JSON. Paste the entire object. This asks for one timestamp from a previously populated day without using the SQL planner.

```json
{
  "queryType": "scan",
  "dataSource": "PRODUCT_WISE",
  "intervals": ["2026-03-31T00:00:00Z/2026-04-01T00:00:00Z"],
  "columns": ["__time"],
  "resultFormat": "list",
  "limit": 1,
  "context": {"timeout": 15000, "useCache": false, "populateCache": false}
}
```

**Stop here.** Put the three counts, catalog result and native outcome (row, empty, or exact error with host and time) in sms. Omit business rows and credentials.

- Native row plus missing catalog entry points toward incomplete SQL schema discovery. One row does not establish report completeness.
- Native handshake failure shows the data path also fails. Send the timestamp and target host to the incident owner.
- Empty native output is inconclusive. A segment interval can cover a day with no rows.

Keep affected routes paused until representative SQL and known financial totals pass. The previous recovery commands are retained in Git history at 117b63d.
