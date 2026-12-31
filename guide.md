# Dashboard HTTP 500 | Druid diagnostic guide

**Start on fcproddruidhist7.** If the terminal still shows “Enter the exact Druid service unit on this host” or a continuation prompt, press **Ctrl+C** once. Wait for the normal shell prompt. Copy **one code box** at a time using GitHub’s copy button, press Enter and wait for the prompt to return. Each box is a single independent Bash line. Do not paste the whole page.

Use authorized Linux sessions on the Druid servers. These checks require no passwords in commands, restarts, configuration changes or package installation. If a tool is missing, record that and continue.

| Incident detail | Value |
|---|---|
| Dashboard error | 31 Dec 2026, 12:01:48.234 IST / 06:31:48.234 UTC |
| Search window | 11:59–12:04 IST / 06:29–06:34 UTC on 31 Dec |
| Request | ProductWiseService, YSA, business date 19 May 2026 |
| Druid response | HTTP 500, ChannelException, Faulty channel in resource pool |
| Reported peer | 10.190.224.98 port 8284 |

The business date is separate from the log date. The response identifies a peer. It does not establish which process or network link failed. The earlier Dashboard 200 belongs to another request.

## 1. Historical 7 only — 10.190.224.98

Confirm the actual host inside the session. The SSH window title may show the jump host.

```bash
hostname -s
```

```bash
date -Is
```

Expect **fcproddruidhist7**. The screenshot confirms **druid-historical.service**. Ignore dbus-broker.service, which belongs to the operating system.

```bash
systemctl show druid-historical.service -p LoadState -p ActiveState -p MainPID -p NRestarts -p ExecMainStartTimestamp -p WorkingDirectory -p StandardOutput
```

```bash
journalctl -u druid-historical.service --utc --since '2026-12-31 06:29:00 UTC' --until '2026-12-31 06:34:00 UTC' --no-pager -o short-iso | grep -Ei -C 4 'Faulty channel|ChannelException|ClosedChannel|reset by peer|Broken pipe|timed? ?out|SSLHandshake|OutOfMemory|GC pause|Pause Full|Killed process|Starting|Stopping|10[.]190[.]224[.]98:8284'
```

If the filtered output is empty, check whether any messages were recorded. If empty or only startup messages appear, use section 4.

```bash
journalctl -u druid-historical.service --utc --since '2026-12-31 06:29:00 UTC' --until '2026-12-31 06:34:00 UTC' --no-pager -o short-iso | tail -n 40
```

Check for a listener on 8284 and count current connections by state. A missing listener warrants immediate service-owner review. An empty connection count alone can mean the node is idle.

```bash
ss -lnt 'sport = :8284'
```

```bash
ss -Hant 'sport = :8284' | awk '{print $1}' | sort | uniq -c
```

Run section 3 here before leaving this host.

## 2. Brokers — repeat on each of the four hosts

Use separate sessions for fcproddruidbroker1 (.86), broker2 (.87), broker3 (.88) and broker4 (.89) on 10.190.224.x. Record the hostname alongside each result.

```bash
hostname -s
```

```bash
systemctl list-units --all --type=service --no-pager --plain | grep -Ei 'druid.*broker|broker.*druid'
```

If the output lists **druid-broker.service**, run the next three boxes as written. If the unit differs, replace only druid-broker.service with the listed Druid unit. If none appears, use section 4 and the cluster log viewer.

```bash
systemctl show druid-broker.service -p LoadState -p ActiveState -p MainPID -p NRestarts -p ExecMainStartTimestamp -p WorkingDirectory -p StandardOutput
```

```bash
journalctl -u druid-broker.service --utc --since '2026-12-31 06:29:00 UTC' --until '2026-12-31 06:34:00 UTC' --no-pager -o short-iso | grep -Ei -C 4 'Faulty channel|ChannelException|ClosedChannel|reset by peer|Broken pipe|timed? ?out|SSLHandshake|OutOfMemory|GC pause|Pause Full|Killed process|Starting|Stopping|10[.]190[.]224[.]98:8284'
```

If the filtered output is empty, check whether any messages were recorded. If empty or only startup messages appear, use section 4.

```bash
journalctl -u druid-broker.service --utc --since '2026-12-31 06:29:00 UTC' --until '2026-12-31 06:34:00 UTC' --no-pager -o short-iso | tail -n 40
```

Check the current path to Historical 7. A successful connection confirms TCP reachability only. A timeout or refusal should be recorded with the source Broker and timestamp.

```bash
ss -Hant 'dst 10.190.224.98 and dport = :8284' | awk '{print $1}' | sort | uniq -c
```

```bash
nc -vz -w 5 10.190.224.98 8284
```

If nc is unavailable, use this single TCP check instead.

```bash
timeout 5 bash -c 'exec 3<>/dev/tcp/10.190.224.98/8284' && echo 'TCP connected' || echo 'TCP check failed or unavailable'
```

## 3. Historical 7 and each Broker — host health

Check kernel events across retained boots for the incident. Permission errors require access from the host administrator.

```bash
journalctl --utc --since '2026-12-31 06:29:00 UTC' --until '2026-12-31 06:34:00 UTC' --no-pager -o short-iso _TRANSPORT=kernel | grep -Ei 'oom|out of memory|killed process|link down|reset|I/O error'
```

The following measurements describe **now**. Compare them with retained monitoring graphs for the incident window. Check available memory, swap activity, disk wait, full filesystems, Java process age and thread count. Skip iostat if unavailable.

```bash
uptime
```

```bash
free -h
```

```bash
vmstat 1 5
```

```bash
df -hT -l
```

```bash
ps -C java -o pid,etime,pcpu,pmem,rss,nlwp
```

```bash
iostat -xz 1 3
```

## 4. If journal logs are missing — application logs and archives

Use the centralized log viewer first. Select each host, the UTC window above and search for **Faulty channel in resource pool**, **ChannelException** and **10.190.224.98:8284** separately. Expand the matching trace through the last **Caused by**. Search request logs for the matching SQL query ID and native query IDs where available.

For local files, list open Java log paths and common log directories. Use the service working directory from section 1 or 2 if logs are elsewhere.

```bash
find /proc/[0-9]*/fd -maxdepth 1 -lname '*druid*log*' -printf '%l\n' 2>/dev/null | sort -u
```

```bash
find /var/log /opt/druid /usr/local/druid -maxdepth 4 -type f \( -iname '*historical*' -o -iname '*broker*' -o -iname '*gc.log*' -o -iname '*request.log*' \) -print 2>/dev/null | head -n 60
```

In this box only, replace **LOG_FILE** with the full path of one incident-day plain or gzip log. Repeat for the service, request and GC logs. The filter covers UTC and IST timestamps. For other formats or uptime-only GC logs use the monitoring timeline.

```bash
zgrep -E -C 5 '2026-12-31[T ](06:2[9]|06:3[0-4]|11:59|12:0[0-4]):' 'LOG_FILE' | grep -Ei -C 4 'Faulty channel|ChannelException|ClosedChannel|reset by peer|Broken pipe|timed? ?out|SSLHandshake|OutOfMemory|GC pause|Pause Full|Killed process|Starting|Stopping|10[.]190[.]224[.]98:8284|Pause Young|PRODUCT_WISE' | head -n 150
```

## 5. Interpret and hand off

| Observation | Next check |
|---|---|
| Several Brokers report .98 at the same time | Compare Historical 7 restarts, GC pauses, CPU, disk latency and network resets at that second. |
| One Broker reports failures to multiple peers | Inspect that Broker’s JVM, outbound connections, pool errors and network path. |
| One Broker and one peer repeatedly fail | Compare both ends for connection closure, TLS errors and idle timeouts on the path. |
| All checks look healthy now | Preserve historical evidence. A current TCP success cannot rule out an earlier failure. |
| No matching records | Verify log retention, timezone and actual routing. Ask the Router team for the upstream Broker and request ID. |

**Return one row per host** in the internal incident ticket. Include only sanitized excerpts. Remove credentials, tokens, SQL payloads and financial data.

| Host | UTC error time | Query ID or unavailable | First error and deepest cause | Restart / GC / network evidence | TCP result and test time |
|---|---|---|---|---|---|
| Historical 7 | | | | | Listener |
| Broker 1 | | | | | |
| Broker 2 | | | | | |
| Broker 3 | | | | | |
| Broker 4 | | | | | |

Ask the Dashboard team to correlate the failing request on pod suffix **8x7vz**, thread **http-nio-9015-exec-5**, at 06:31:48 UTC with its completion, retry or fallback. Confirm whether the UI received partial data. Keep this incident separate from earlier datasource lookup errors unless query traces connect them.
