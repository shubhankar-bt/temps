# Next step | Check Broker 2 without starting it

Only .86 is registered. Leave it running. Keep affected reports paused.

## 1. Confirm the standby host

Use an authorized SSH session on **fcproddruidbroker2 (10.190.224.87)** from the earlier inventory. If it was retired, is inaccessible or is under maintenance, stop and report that. Do not run these checks on .86.

```bash
hostname -s && date -Is
```

Continue only if the name is fcproddruidbroker2.

## 2. Check the service and listener

```bash
systemctl show druid-broker.service -p LoadState -p ActiveState -p SubState -p MainPID -p Result -p ExecMainExitTimestamp -p ExecMainStatus -p NRestarts
```

```bash
ss -lntp 'sport = :8283'
```

## 3. Check the last recorded stop or failure

```bash
journalctl -u druid-broker.service --no-pager -n 250 -o short-iso | grep -Ei 'Stopping|Stopped|Started|Main process exited|Failed with result|Killed|Out of memory|Start request repeated' | tail -n 12
```

If the journal is empty, check the known application log path once.

```bash
tail -n 3000 /media/production-setup/apache-druid-34.0.0/log/broker.log | grep -Ei 'Stopping|Stopped|Shutdown|Failed to handshake|protocol_version|Metadata refresh failed|BindException|FATAL' | cut -c 1-220 | tail -n 10
```

**Stop here.** Return the sanitized output and any known shutdown reason in sms. An inactive service with a successful exit can still be intentionally offline. An active but unregistered service needs a discovery check. Do not start or route to .87 yet. Confirm with the routing owner how to keep it isolated from automatic production traffic during testing.
