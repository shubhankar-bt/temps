# One remaining check | Run JSON in the existing Query tab

There is no separate native console. Use the same signed-in Druid Console where you ran the SQL queries.

1. Click **Query** at the top. Click **+** next to Tab 1 to open a blank tab.
2. Leave the engine beside **Run** on **Auto**. If the editor contains SQL, click inside and press **Ctrl+A**.
3. Copy the entire box below, including the opening and closing braces. Paste it alone into the editor. Auto detects JSON. Click **Run** once.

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

If you see a SQL syntax error at the opening brace, check that the engine is **Auto**, clear the editor and paste only the JSON. If it still fails, capture the engine label and error.

**Return only the outcome in sms** — timestamp returned, empty result, or error with host and time. No credentials or business data.

A timestamp confirms that a native query can read at least one row even though the SQL catalog is empty for PRODUCT_WISE. An empty result is inconclusive. A handshake failure means native access was also affected. Keep affected reports paused. No restart, data reload or configuration changes.

[Druid native query instructions](https://druid.apache.org/docs/latest/querying/)
