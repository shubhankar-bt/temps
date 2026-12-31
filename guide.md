# Historical 10 | Recover the missing error details

Stay on **fcproddruidhist10 (10.190.224.101)**. Run the two boxes in Bash. No SQL, restart or cache cleanup.

## 1. Check the exact Broker timeout window

This reads 16:37:10–16:37:30 IST on 31 December. It includes the seconds before the Broker failed at 16:37:28. It skips the later 16:37:41 burst. If there are more than 20 matches, the count tells us.

```bash
awk '/^[0-9][0-9][0-9][0-9]-/ {w=($0 ~ /^2026-12-31T16:37:(1[0-9]|2[0-9]|30)/)} w && /WARN|ERROR|Caused by:|ef3598c4|[Hh]andshake|[Pp]ause/ {n++; if(n<=20) print FNR,$0} END {print "Window matches:",n+0}' /media/production-setup/apache-druid-34.0.0/log/historical.log
```

Zero matches means no matching log evidence in that window. A TLS failure may happen before a SQL request reaches the Historical.

## 2. Extract the later segment failure without cutting the message

This shows the first two complete load errors and nested causes from 16:37:41. Include the last **Caused by** line if present.

```bash
awk '/^[0-9][0-9][0-9][0-9]-/ {w=($0 ~ /^2026-12-31T16:37:41/); if(w && /Failed to load segment/) {n++; if(n<=2) print FNR,$0}} w && /Caused by:|FileNotFoundException|AccessControlException|Permission denied|No space left|UnknownHostException|SocketTimeoutException/ && !/Failed to load segment/ {if(++c<=12) print FNR,$0} END {print "Load errors:",n+0}' /media/production-setup/apache-druid-34.0.0/log/historical.log
```

If both counts are zero or the file has rotated, use the same commands with historical.20261231.log in place of historical.log only if that archive exists.

**Stop here.** Put both results in sms. Keep exception types and error text. Remove credentials, tokens, signed URLs and business data. If monitoring history is available, include any JVM pauses or CPU spikes on .101 at 16:37:18–28 IST. Leave storage and TLS settings unchanged.
