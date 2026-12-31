# Recovery decision | Check for an existing healthy Broker

**Keep Broker 1 running.** Do not restart it, change TLS, clear caches or send traffic to an unverified endpoint. Keep affected financial reports paused. No more Broker log extraction.

## 1. Druid Console → Query

Run once to check whether another Broker is now registered.

```sql
SELECT "host", "tls_port", "server" FROM sys.servers WHERE UPPER("server_type") = 'BROKER' ORDER BY "host"
```

If SQL fails, use Console → Services and filter for Broker. Confirm the result with the production routing owner. Registration alone does not prove health.

## 2. Follow only the matching branch

- **Only .86, no Broker, or unknown status** — stop here. Ask the on-call Druid owner to check whether an approved standby with a known-good configuration can be brought up outside live routing. Do not assume earlier Broker addresses are available. Keep .86 running.
- **Another Broker is already available** — ask the routing owner to use its approved direct test route. Verify the responding Broker in its request logs. Run the two queries below on that route and check a known populated dashboard total and drill-down twice. Keep it out of live routing if metadata is missing, totals differ, or any handshake fails. Any traffic change belongs to the incident owner.

```sql
SELECT 1
```

```sql
SELECT "__time" FROM "PRODUCT_WISE" LIMIT 1
```

## Evidence for the Druid and network owners

Correlate existing TLS and network telemetry on Broker .86 and Historical .97:8284 for **31 Dec 2026, 12:12:03–12:12:16 UTC** (17:42:03–17:42:16 IST). Native scan 8d047c28-8300-4a06-8aab-95c2d63cd500 failed after 10,089 ms. Broker log lines 157705 and 157718 identify the peer and handshake deadline. Check if .97 received the handshake and whether a reply was sent and reached .86. If telemetry is unavailable, record that. The timeout alone does not identify which side stalled.

Return only the Broker list, standby availability and any verified test outcomes in sms. No credentials or business rows.
