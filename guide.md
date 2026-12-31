# Production recovery | Roll back Broker 1 now

**Keep dashboard and analytics traffic paused.** On fcproddruidbroker1 (.86) only, use root Bash. The trial produced protocol_version alerts for .81 and .82 on 8283. The 17:20:34 IST startup sample showed no Broker listener. Do not change any other node.

## 1. Restore the verified backup once

This restarts the only Broker if the current file exactly matches the original plus the trial setting. It skips an already restored file. No overwrite prompt.

```bash
(set -euo pipefail; test "$(hostname -s)" = fcproddruidbroker1; test "$(id -u)" = 0; f=/media/production-setup/apache-druid-34.0.0/conf/druid/cluster/query/broker/runtime.properties; b=/root/fincore-broker-before-tls12; test -f "$f"; test ! -L "$f"; test -s "$b/original"; if cmp -s "$b/original" "$f"; then echo ALREADY_RESTORED; exit 0; fi; { cat "$b/original"; printf '\ndruid.client.https.protocol=TLSv1.2\n'; } | cmp - "$f"; t=$(mktemp "$f.XXXXXX"); trap 'rm -f -- "$t"' EXIT; command cp -a "$b/original" "$t"; cmp "$t" "$b/original"; command mv -fT "$t" "$f"; echo RESTORED; date -Is; systemctl restart druid-broker.service && echo ROLLBACK_RESTARTED)
```

- **RESTORED and ROLLBACK_RESTARTED** — continue to step 2.
- **ALREADY_RESTORED** — no restart performed. Check step 2 and confirm the service restarted after the restore.
- **Files differ, missing backup or any other error** — stop. Do not force overwrite. If RESTORED appeared but restart failed, check service status and escalate to the on-call owner. Do not loop restarts.

## 2. Confirm startup and check only fresh log entries

```bash
systemctl show druid-broker.service -p MainPID -p ActiveState -p SubState -p ExecMainStartTimestamp; ss -lntp 'sport = :8283'
```

Expect active/running, a new PID after rollback and LISTEN on 8283 belonging to that Broker. Allow normal startup time. If absent, keep traffic paused and inspect the command below.

```bash
start=$(systemctl show druid-broker.service -p ExecMainStartTimestamp --value); since=$(date -d "$start" '+%Y-%m-%dT%H:%M:%S') && tail -n 5000 /media/production-setup/apache-druid-34.0.0/log/broker.log | awk -v s="$since" '/^[0-9][0-9][0-9][0-9]-/ {t=substr($0,1,19)} t>=s && /protocol_version|Failed to handshake|Handshake did not complete|ERROR|Started Server/ {print t,substr($0,1,230)}' | tail -n 15
```

## 3. Verify before restoring traffic

After the listener returns, run each separately through the normal Druid Console.

```sql
SELECT 1
```

```sql
SELECT * FROM "PRODUCT_WISE" LIMIT 10
```

Verify a known dashboard total and an Analytics drill-down. If checks fail or new protocol alerts appear, keep traffic paused and involve the incident owner. Otherwise resume under monitoring. This restores the prior configuration only. The original intermittent timeout remains open.

Return the markers, PID, listener, sanitized fresh errors and query outcomes in sms. Keep the backup private.
