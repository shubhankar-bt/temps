# Broker 2 is listening | Verify query readiness

**Do not start or restart either Broker.** .87 may already receive traffic through discovery. Check with the routing owner before treating it as isolated. Keep affected reports paused until validated.

## 1. On fcproddruidbroker2 only

Look for startup and refresh events since 17:59:02 IST. The old 15:39 entries concern the previous shutdown.

```bash
awk '/^[0-9][0-9][0-9][0-9]-/ {t=substr($0,1,19)} t>="2026-12-31T17:59:02" && /Started ServerConnector|Metadata refresh failed|Failed to handshake|Handshake did not complete|protocol_version|Initializing cache|FATAL/ {print t,substr($0,1,210)}' /media/production-setup/apache-druid-34.0.0/log/broker.log | tail -n 12
```

## 2. In Druid Console run each separately

Use the approved Broker 2 route if available. A shared Console can send requests to either Broker.

```sql
SELECT "host", "tls_port" FROM sys.servers WHERE UPPER("server_type") = 'BROKER'
```

```sql
SELECT "__time" AS "broker2_check_1759" FROM "PRODUCT_WISE" LIMIT 1
```

## 3. Back on Broker 2, verify where the second query ran

```bash
grep -F 'broker2_check_1759' /media/production-setup/apache-druid-34.0.0/log/broker.log | grep -F LoggingRequestLogger | tail -n 1 | grep -Eo '^[^ ]+|"success" *: *(true|false)|"sqlQuery/time" *: *[0-9]+'
```

Return the startup lines, Broker list, query outcome and marker result in sms. No financial rows or credentials. No marker means routing remains unconfirmed. A successful marked query verifies only that request. Verify complete dashboard and drill-down totals through the intended route before resuming traffic.