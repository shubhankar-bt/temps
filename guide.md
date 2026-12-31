# Broker 1 | Check why readiness is unconfirmed

On **fcproddruidbroker1 (.86)** run these two read-only boxes as root. Keep traffic paused pending verification. **Do not restart again.** Notify the Druid on-call owner now if production queries are unavailable.

## 1. Check port 8283 without filtering by PID

```bash
date -Is; p=$(systemctl show druid-broker.service -p MainPID --value); echo "Main PID $p"; ps -p "$p" -o pid,ppid,comm,etime; ss -lntp 'sport = :8283'; ss -Hlntp | grep -F "pid=$p,"
```

A header without LISTEN means no listener was visible in this host network namespace. If a different process owns 8283, keep its PID and name. Do not stop it. The previous filter could hide that row.

## 2. Check startup messages since the rollback

```bash
awk '/^[0-9][0-9][0-9][0-9]-/ {t=substr($0,1,19)} t>="2026-12-31T17:22:40" && !/LoggingRequestLogger/ && /Started|Starting|STARTED|ServerConnector|BindException|Address already in use|[Ii]nitializ|[Mm]etadata[Cc]ache|[Ll]ifecycle|protocol_version|FATAL|ERROR/ {print t,substr($0,1,230)}' /media/production-setup/apache-druid-34.0.0/log/broker.log | tail -n 25
```

Return both outputs in sms after redacting secrets and business data. If there is no listener, stop here and escalate with the logs. If the Broker is listening, run these separately in the Console and report success or the error only.

```sql
SELECT 1
```

```sql
SELECT * FROM "PRODUCT_WISE" LIMIT 10
```

Verify a known dashboard total and drill-down before resuming traffic. No further configuration edits.
