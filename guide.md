# Production | Broker 1 TLS change and rollback

**Only fcproddruidbroker1 (10.190.224.86), as root in Bash.** One active Broker means queries will be interrupted during restart and may fail while metadata reloads. Use a low-traffic maintenance window, pause new dashboard traffic through normal operations and let running queries finish. Keep this page and SSH open. Use only where TLS 1.2 is permitted. This tests an outbound client setting and can affect every internal HTTPS destination contacted by the Broker. It does not disable certificate checks.

Copy one whole box at a time. **Stop if the expected marker is missing.** No change to common properties, JVM flags, Historicals, caches or application code. Do not paste command output containing secrets.

## 1. Check host and back up

Expect **BACKUP_OK**. This checks the running Broker’s config directory, common TLS setting and absence of a Broker override. The backup directory is /root/fincore-broker-before-tls12. An existing backup stops the command. Keep it.

```bash
(set -eu; test "$(hostname -s)" = fcproddruidbroker1; test "$(id -u)" = 0; f=/media/production-setup/apache-druid-34.0.0/conf/druid/cluster/query/broker/runtime.properties; b=/root/fincore-broker-before-tls12; test -f "$f"; test ! -L "$f"; systemctl is-active druid-broker.service; p=$(systemctl show druid-broker.service -p MainPID --value); tr '\0' '\n' < "/proc/$p/cmdline" | grep -F '/media/production-setup/apache-druid-34.0.0/conf/druid/cluster/query/broker' >/dev/null; if tr '\0' '\n' < "/proc/$p/cmdline" | grep -q '^-Ddruid\.client\.https\.protocol='; then exit 1; fi; grep -Ex 'druid\.client\.https\.protocol=TLSv1\.3[[:space:]]*' /media/production-setup/apache-druid-34.0.0/conf/druid/cluster/_common/common.runtime.properties; test "$(grep -Ec '^[[:space:]]*druid\.client\.https\.protocol([[:space:]:=]|$)' "$f")" = 0; umask 077; mkdir "$b"; cp -a "$f" "$b/original"; cmp "$f" "$b/original"; echo BACKUP_OK)
```

## 2. Add the Broker-only override

Expect **OVERRIDE_OK**. The command checks that the original file has not changed and atomically replaces it with a copy containing one extra setting. The running process remains unchanged until restart.

```bash
(set -eu; test "$(hostname -s)" = fcproddruidbroker1; test "$(id -u)" = 0; f=/media/production-setup/apache-druid-34.0.0/conf/druid/cluster/query/broker/runtime.properties; b=/root/fincore-broker-before-tls12; test -f "$f"; test ! -L "$f"; cmp "$f" "$b/original"; t=$(mktemp "$f.XXXXXX"); trap 'rm -f -- "$t"' EXIT; cp -a "$f" "$t"; printf '\ndruid.client.https.protocol=TLSv1.2\n' >> "$t"; { cat "$b/original"; printf '\ndruid.client.https.protocol=TLSv1.2\n'; } | cmp - "$t"; mv -fT "$t" "$f"; echo OVERRIDE_OK)
```

## 3. Restart once

**The outage begins here.** Expect **RESTART_RETURNED**. If restart fails go to rollback. An active service alone does not prove readiness.

```bash
(set -eu; test "$(hostname -s)" = fcproddruidbroker1; test "$(id -u)" = 0; f=/media/production-setup/apache-druid-34.0.0/conf/druid/cluster/query/broker/runtime.properties; b=/root/fincore-broker-before-tls12; test -f "$f"; test ! -L "$f"; { cat "$b/original"; printf '\ndruid.client.https.protocol=TLSv1.2\n'; } | cmp - "$f"; systemctl restart druid-broker.service; echo RESTART_RETURNED)
```

## 4. Verify startup before reopening traffic

Run this immediately and again after normal startup time. Expect active, a new nonzero PID and a listener on 8283. If startup fails, the service loops, required destinations reject TLS or the Broker cannot serve its normal queries, roll back.

```bash
systemctl show druid-broker.service -p ActiveState -p SubState -p MainPID -p NRestarts -p ExecMainStartTimestamp; ss -lnt 'sport = :8283'; tail -n 250 /media/production-setup/apache-druid-34.0.0/log/broker.log | grep -Ei 'ERROR|Failed to handshake|Handshake did not complete|protocol_version|PKIX|no appropriate protocol|Faulty channel' | cut -c 1-220 | tail -n 10
```

Check timestamps against the new startup time. Ignore older errors. In Console run each query separately.

```sql
SELECT 1
```


```sql
SELECT * FROM "PRODUCT_WISE" LIMIT 10
```

Confirm the query went through Broker 1. Repeat the limited query twice about 40 seconds apart, then verify one known Dashboard total and one Analytics drill-down. Do not share result rows. Recheck the log command for fresh errors. If the same stalls recur, restore the baseline. If healthy, resume normal traffic and monitor typical load and idle periods. Verify the negotiated protocol with approved TLS telemetry before attributing improvement to TLS. Restart alone also clears pooled connections.

## Rollback only — skip during normal validation

This checks that only the expected override differs from the backup, restores the original and restarts Broker 1. Expect **RESTORED** and **ROLLBACK_RESTARTED**. If comparison fails, stop and reconcile the competing change with the deployment owner. If RESTORED appears but restart fails, check systemctl status druid-broker.service --no-pager and the service journal immediately. Do not loop restarts.

```bash
(set -eu; test "$(hostname -s)" = fcproddruidbroker1; test "$(id -u)" = 0; f=/media/production-setup/apache-druid-34.0.0/conf/druid/cluster/query/broker/runtime.properties; b=/root/fincore-broker-before-tls12; test -f "$f"; test ! -L "$f"; { cat "$b/original"; printf '\ndruid.client.https.protocol=TLSv1.2\n'; } | cmp - "$f"; t=$(mktemp "$f.XXXXXX"); trap 'rm -f -- "$t"' EXIT; cp -a "$b/original" "$t"; cmp "$t" "$b/original"; mv -fT "$t" "$f"; echo RESTORED; systemctl restart druid-broker.service && echo ROLLBACK_RESTARTED)
```

Repeat step 4. Keep the backup private. Record the new PID, restart time, query durations and only new error lines in sms. If retained after validation, reconcile the setting in the managed Broker configuration to avoid losing it on redeployment.

[Druid internal SSLContext reference](https://druid.apache.org/docs/latest/development/extensions-core/simple-client-sslcontext/)
