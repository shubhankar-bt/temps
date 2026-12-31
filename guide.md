# Next check | Historical 10 only

SSH to **10.190.224.101**. Use one Bash window. No Broker commands, Console queries, restarts or TLS changes.

## 1. Confirm the server and clock

```bash
hostname -s && date -Is && systemctl show druid-historical.service -p ActiveState -p ExecMainStartTimestamp -p WorkingDirectory
```

Expect **fcproddruidhist10**. If the hostname differs, stop and switch hosts. The failed query ended on 31 December 2026 at **16:37:28 IST / 11:07:28 UTC**. Check the preceding seconds as well.

## 2. Look for server-side errors during the same minute

Run both boxes. The first checks systemd. The second checks existing plain or compressed Druid files using both UTC and IST timestamps. It skips missing archives.

```bash
journalctl -u druid-historical.service --utc --since '2026-12-31 11:06:50 UTC' --until '2026-12-31 11:07:59 UTC' --no-pager -o short-iso | grep -Ei 'WARN|ERROR|handshake|SSL|timeout|reset|rejected|pause|outofmemory|ef3598c4' | cut -c 1-260 | tail -n 25
```

```bash
for f in /media/production-setup/apache-druid-34.0.0/log/historical{.log,.out,.20261231.log,.20261231.log.gz}; do [ -f "$f" ] || continue; echo "$f"; zgrep -Ei '2026-12-31[T ](16:36:5[0-9]|16:37:[0-5][0-9]|11:06:5[0-9]|11:07:[0-5][0-9])' "$f" | grep -Ei 'WARN|ERROR|handshake|SSL|timeout|reset|rejected|pause|outofmemory|ef3598c4' | cut -c 1-260 | tail -n 25; done
```

If no filenames appear, run this to locate the logs.

```bash
find /media/production-setup /var/log/druid -maxdepth 5 -type f \( -iname '*historical*log*' -o -name 'historical.out' -o -name '*gc.log*' \) -print 2>/dev/null | head -n 25
```

## 3. Check for a matching resource stall

In your monitoring dashboard select **fcproddruidhist10**, 31 Dec, **16:36:50–16:37:59 IST**. Look for GC pauses, CPU saturation, busy Jetty threads versus maximum, and network drops around **16:37:18–28**. If graphs are unavailable, say so.

**Stop here.** Put the hostname, matching errors and any spike times in sms. Redact tokens, credentials and query contents. If no events match, include the filenames and say “no matching lines”. A handshake can stall before a query reaches the server request log, so silence alone does not clear the host.
