# Restore Broker 1 startup | Production incident

**Keep user traffic drained at the application or Router. Alert the Druid on-call owner now.** This temporary workaround allows the Broker to open before schema discovery finishes. It can expose missing tables. Do not serve financial reports until data checks pass. No TLS changes.

## 1. On fcproddruidbroker1 as root, check whether it recovered


```bash
date -Is; systemctl show druid-broker.service -p MainPID -p ActiveState; ss -lntp 'sport = :8283'
```

If LISTEN appears, skip step 2 and go directly to step 3. If PID differs from 2211759, stop and reassess. Do not restart a recovered Broker.

## 2. Only if still down and traffic is drained

This single Bash line takes a thread snapshot, verifies the startup thread is waiting on metadata, checks the restored baseline, saves a separate backup, adds **druid.sql.planner.awaitInitializationOnStart=false** to the Broker only and restarts once. Copy the entire box. Do not run it if the Broker can automatically serve live clients before validation.

```bash
(set -euo pipefail; test "$(hostname -s)" = fcproddruidbroker1; test "$(id -u)" = 0; f=/media/production-setup/apache-druid-34.0.0/conf/druid/cluster/query/broker/runtime.properties; b=/root/fincore-broker-schema-recovery; test -f "$f"; test ! -L "$f"; p=$(systemctl show druid-broker.service -p MainPID --value); test "$p" = 2211759; cmp "$f" /root/fincore-broker-before-tls12/original; test -z "$(ss -Hlnt 'sport = :8283' || echo ERROR)"; /media/production-setup/java_home/bin/jcmd "$p" Thread.print | awk 'BEGIN{RS=""} /SegmentMetadataCache[.]awaitInitialization/ && /BrokerSegmentMetadataCache[.]start/ {ok=1} END{if(!ok){print "STOP: startup wait unconfirmed"; exit 1} print "WAIT_CONFIRMED"}'; test "$(grep -Ec '^[[:space:]]*druid\.sql\.planner\.awaitInitializationOnStart' "$f")" = 0; umask 077; mkdir "$b"; command cp -a "$f" "$b/original"; command cp -a "$f" "$b/trial"; printf '\ndruid.sql.planner.awaitInitializationOnStart=false\n' >> "$b/trial"; test -z "$(ss -Hlnt 'sport = :8283' || echo ERROR)"; test "$(systemctl show druid-broker.service -p MainPID --value)" = "$p"; cmp "$b/original" "$f"; t=$(mktemp "$f.XXXXXX"); trap 'rm -f -- "$t"' EXIT; command cp -a "$b/trial" "$t"; cmp "$b/trial" "$t"; command mv -fT "$t" "$f"; echo FILE_CHANGED; systemctl restart druid-broker.service; echo RESTART_RETURNED)
```

Expect WAIT_CONFIRMED, FILE_CHANGED and RESTART_RETURNED. If any marker is missing, stop and report the output. Do not bypass a guard. If FILE_CHANGED appeared but restart failed, involve the incident owner before further changes.

## 3. Verify actual availability


```bash
systemctl show druid-broker.service -p ActiveState -p MainPID -p ExecMainStartTimestamp; ss -lntp 'sport = :8283'; tail -n 2000 /media/production-setup/apache-druid-34.0.0/log/broker.log | grep -E 'Started ServerConnector|Metadata refresh failed|Failed to handshake|Handshake did not complete|BindException|FATAL' | tail -n 12
```

Compare timestamps to the new startup. If still starting, repeat this read-only check after 60 seconds. If still no listener, keep traffic drained and escalate. No restart loop.

From the maintenance console, run each query separately after LISTEN.

```sql
SELECT 1
```


```sql
SELECT "TABLE_NAME" FROM INFORMATION_SCHEMA.TABLES WHERE "TABLE_SCHEMA" = 'druid' AND "TABLE_NAME" = 'PRODUCT_WISE'
```


```sql
SELECT * FROM "PRODUCT_WISE" LIMIT 10
```

Verify all required datasources and a known populated Dashboard total and Analytics drill-down. Check repeated requests for failures. A listener or SELECT 1 alone is insufficient. If metadata refresh keeps failing or expected totals are absent, keep affected routes paused. Return only markers, listener status, errors and pass/fail results in sms.

## Undo only when coordinated with the incident owner

This restores the verified previous file and restarts. The startup wait may recur. Prefer restoring after fixing the TLS failure with standby coverage or a planned outage.

```bash
(set -euo pipefail; test "$(hostname -s)" = fcproddruidbroker1; test "$(id -u)" = 0; f=/media/production-setup/apache-druid-34.0.0/conf/druid/cluster/query/broker/runtime.properties; b=/root/fincore-broker-schema-recovery; test -f "$f"; test ! -L "$f"; cmp "$b/trial" "$f"; t=$(mktemp "$f.XXXXXX"); trap 'rm -f -- "$t"' EXIT; command cp -a "$b/original" "$t"; cmp "$b/original" "$t"; command mv -fT "$t" "$f"; echo FILE_CHANGED; systemctl restart druid-broker.service; echo RESTART_RETURNED)
```

[Druid 34 startup logic](https://github.com/apache/druid/blob/druid-34.0.0/sql/src/main/java/org/apache/druid/sql/calcite/schema/BrokerSegmentMetadataCache.java) · [Configuration binding](https://github.com/apache/druid/blob/druid-34.0.0/sql/src/main/java/org/apache/druid/sql/calcite/planner/CalcitePlannerModule.java)
