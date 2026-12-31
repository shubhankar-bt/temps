# Next check | Locate the missing GLIF segment

**Preserve existing files.** Do not clear /tmp, delete segment caches, restart services or edit metadata. The published path may point to the only copy. These checks are read-only.

## 1. Historical 10 (.101) — check the service’s view

Run each box separately. The first checks the exact path through the running Historical process, including any private /tmp mount.

```bash
pid=$(systemctl show druid-historical.service -p MainPID --value); if [ -d "/proc/$pid/root" ]; then hostname -s; systemctl show druid-historical.service -p PrivateTmp; namei -l "/proc/$pid/root/tmp/druid/localStorage/GLIF/2026-12-26T00:00:00.000Z_2026-12-27T00:00:00.000Z/2026-12-30T10:23:16.133Z/405/index"; else echo 'Historical PID unavailable'; fi
```

Count distinct missing GLIF partitions in a recent sample. This count covers only the end of the current log. Zero does not rule out earlier failures.

```bash
tail -n 100000 /media/production-setup/apache-druid-34.0.0/log/historical.log | grep -F 'Caused by: java.lang.IllegalArgumentException:' | grep -F 'does not exist' | grep -F '/tmp/druid/localStorage/GLIF/2026-12-26T00:00:00.000Z_2026-12-27T00:00:00.000Z/2026-12-30T10:23:16.133Z/' | grep -Eo '/[0-9]+/index' | sort -u | wc -l
```

## 2. Druid Console → Tasks — find the writer

Filter for GLIF on **30 Dec 2026** around **10:23 UTC / 15:53 IST**. The data interval starts 26 Dec. Check the successful task and its subtasks for the worker that pushed partition 405. Use the task log if the host field is blank. If an external job published it, identify that job’s writer instead. If unknown, stop and report the task ID and type. Do not guess the host.

## 3. On the identified writer only

Check the host path and backing filesystem. If the task ran in a container or private mount, a missing host path is inconclusive. Check retained task volumes with the platform team.

```bash
hostname -s; namei -l '/tmp/druid/localStorage/GLIF/2026-12-26T00:00:00.000Z_2026-12-27T00:00:00.000Z/2026-12-30T10:23:16.133Z/405/index'; findmnt -T /tmp/druid/localStorage -o TARGET,SOURCE,FSTYPE
```

Check only storage settings in the cluster configuration. A missing setting here does not exclude runtime overrides.

```bash
grep -rHE --include='*runtime.properties' '^[[:space:]]*druid[.]storage[.](type|storageDirectory)[[:space:]]*=' /media/production-setup/apache-druid-34.0.0/conf/druid/cluster
```

**Stop here.** Put the path results, count, writer identity and storage settings in sms. Redact credentials and sensitive mount details. If the file exists only on the writer, preserve it for recovery. If missing there too, check backups and original source retention. Changing storage settings alone will not repair an already published local path.
