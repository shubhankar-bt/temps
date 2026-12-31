# Broker 1 | Verify readiness after rollback

**Do not restart again.** The original file was restored and the Broker restarted at 17:22:40 IST. The first port check returned only a header. Keep traffic paused pending validation.

## 1. On fcproddruidbroker1 (.86), run this one box

It checks the current Broker PID and waits up to one minute for that process to listen on TLS port 8283. Run as root in Bash.

```bash
date -Is; systemctl show druid-broker.service -p MainPID -p ActiveState -p SubState -p ExecMainStartTimestamp; p=$(systemctl show druid-broker.service -p MainPID --value); for i in {1..12}; do if ss -Hlntp 'sport = :8283' | grep -F "pid=$p,"; then echo BROKER_LISTENING; break; fi; sleep 5; done; date -Is
```

## 2. If BROKER_LISTENING is missing

Run this on the same host. Keep traffic paused and escalate to the Druid on-call owner with the output. Skip step 3. The timeout to .100 is an outbound failure and does not by itself explain an absent inbound listener.

```bash
p=$(systemctl show druid-broker.service -p MainPID --value); ss -Hlntp | grep -F "pid=$p,"; tail -n 12000 /media/production-setup/apache-druid-34.0.0/log/broker.log | awk '/^[0-9][0-9][0-9][0-9]-/ {t=substr($0,1,19)} t>="2026-12-31T17:22:40" && /STARTED|Started|Starting|BindException|Unable to start|Failed to start|initialization|metadata refresh|protocol_version|FATAL|ERROR/ {print t,substr($0,1,220)}' | tail -n 20
```

## 3. If BROKER_LISTENING appears

Run each query separately in the normal Druid Console.

```sql
SELECT 1
```

```sql
SELECT * FROM "PRODUCT_WISE" LIMIT 10
```

Check a known Dashboard total and Analytics drill-down through the normal route. If any check fails, keep traffic paused and notify the incident owner. If all pass, coordinate monitored resumption. The intermittent TLS timeout is still open.

Return the listener result and either step 2 output or step 3 outcomes in sms. Omit sensitive data and SQL rows.
