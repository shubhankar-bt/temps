# UAT Redis HA — remaining steps

**Start here.** The three HA pods, their PVCs, the ACL update and all 16 application patch dry runs are complete. The source BGSAVE and backup copy into fc-ha-0 succeeded. Restore failed while loading the RDB because Redis Stack modules were not configured. The correction is ready to apply. No new Redis primary is active yet.

## START HERE — apply the Redis Stack compatibility correction

Source Redis 7.4.7 is running Redis Stack with six modules (RedisCompat, Search 2.10.20, TimeSeries 1.12.6, JSON 2.8.9, Bloom 2.8.16 and Gears 2.0.20). The initial loader omitted those modules. The existing RDB checksum passed, and the staged primary contains dump.rdb with no seed/release markers shown. We will load the same modules and arguments in the temporary restore process and all actual Redis data containers. Sentinel remains unchanged.

The correction is committed in common.sh, seed.sh, start.sh and manage.sh. Script syntax and configuration generation were tested locally. Actual Redis Stack libraries and module-compatible restore must be validated on UAT.

### A. Confirm all seven libraries are present

~~~bash
(
  set -euo pipefail
  bash ha.sh UAT verify
  for pod in fc-ha-0 fc-ha-1 fc-ha-2; do
    redis_uat_ctl exec "$pod" -c redis -- sh -c 'for f in rediscompat.so redisearch.so redistimeseries.so rejson.so redisbloom.so redisgears.so libredisgears_v8_plugin.so; do test -r "/opt/redis-stack/lib/$f" || { echo "Missing $f"; exit 1; }; done; test ! -e /data/seeded && test ! -e /data/release && test ! -e /data/appendonlydir && echo "Libraries OK, still staged"'
  done
)
~~~

Expect three Libraries OK messages. Stop if any file is missing or a pod was already initialized.

### B. Update the four scripts in the existing local Redis-CMD folder

Copy the entire block into PuTTY (not Vim). This updates only the known lines and is safe to repeat if those lines were already updated. No new image or external download is needed.

~~~bash
python3 - <<'PY'
from pathlib import Path
base = Path("scripts")
changes = {}
common = base / "common.sh"
content = common.read_text()
helper = r'''# Redis Stack images use these same module arguments in their original launcher.
# Plain Redis images have no Stack library directory and require no modules.
redis_module_config() {
  lib=/opt/redis-stack/lib
  [ -d "$lib" ] || return 0
  for file in rediscompat.so redisearch.so redistimeseries.so rejson.so redisbloom.so redisgears.so libredisgears_v8_plugin.so; do
    [ -r "$lib/$file" ] || { echo "Missing Redis Stack library: $lib/$file" >&2; return 1; }
  done
  printf '%s\n' \
    "loadmodule $lib/rediscompat.so" \
    "loadmodule $lib/redisearch.so MAXSEARCHRESULTS 10000 MAXAGGREGATERESULTS 10000" \
    "loadmodule $lib/redistimeseries.so" \
    "loadmodule $lib/rejson.so" \
    "loadmodule $lib/redisbloom.so" \
    "loadmodule $lib/redisgears.so v8-plugin-path $lib/libredisgears_v8_plugin.so"
}
'''
if "redis_module_config() {" not in content:
    content = content.rstrip() + "\n\n" + helper
elif helper.strip() not in content:
    raise SystemExit("STOP: unexpected module helper; inspect common.sh")
changes[common] = content
replacements = [
    ("seed.sh", "redis-server /tmp/seed.conf --port", "redis_module_config >> /tmp/seed.conf || { rm -f /tmp/seed.conf; exit 1; }\nredis-server /tmp/seed.conf --port"),
    ("start.sh", 'END\nif [ "$primary"', 'END\nredis_module_config >> redis.conf\nif [ "$primary"'),
    ("manage.sh", "    test -w /data && test -w /tmp || exit 1", "    redis_module_config >/dev/null\n    test -w /data && test -w /tmp || exit 1"),
]
for name, old, new in replacements:
    f = base / name
    content = f.read_text()
    if new not in content:
        if content.count(old) != 1:
            raise SystemExit("STOP: unexpected script contents: " + name)
        content = content.replace(old, new, 1)
    changes[f] = content
if "resetchannels &fincore:* &notifications:push &notifications:progress" not in changes[base / "start.sh"]:
    raise SystemExit("STOP: notification ACL correction is missing")
for f, content in changes.items():
    f.write_text(content)
    print("Updated", f)
PY
~~~

~~~bash
(
  set -e
  for f in common seed start manage; do sh -n "scripts/$f.sh"; done
  grep -F 'redis_module_config >> /tmp/seed.conf' scripts/seed.sh
  grep -F 'redis_module_config >> redis.conf' scripts/start.sh
)
~~~

### C. Apply the corrected ConfigMap and recreate the staged HA pods

~~~bash
(
  set -euo pipefail
  bash ha.sh UAT verify
  redis_uat_ctl create configmap fc-ha --from-file=scripts/{common,start,probe,seed,manage}.sh --dry-run=client -o yaml | redis_uat_ctl apply -f -
  redis_uat_ctl get configmap fc-ha -o jsonpath='{.data.common\.sh}' | grep -F 'loadmodule $lib/redisearch.so'
)
~~~

Only after the block succeeds, recreate the three staged pods so startup processes read the corrected scripts.

~~~bash
redis_uat_ctl delete pod fc-ha-0 fc-ha-1 fc-ha-2
~~~

Wait for all to become Running (0/2 Ready expected). Then run:

~~~bash
bash ha.sh UAT pods
bash ha.sh UAT verify
redis_uat_ctl exec fc-ha-0 -c redis -- sh -c 'test -s /data/dump.rdb && test ! -e /data/seeded && test ! -e /data/release && echo "RDB present, ready for restore"'
~~~

Expect three verified messages, three Bound PVCs, original Service endpoint unchanged, and RDB present. Do not delete the original Redis or any PVC. If a pod is Pending, wait or describe it.

### D. Resume restoration

Confirm maintenance and all writers paused. If the original Redis received writes since the copied snapshot, follow the fresh snapshot and copy procedure below before restore. If UAT traffic was paused for too long, continue serving from the original Redis until ready for a new maintenance window.

Once the RDB is current, complete the final checks and run the restore/start sequence in Steps 4–5 below. After startup, check the six loaded module versions on every data pod:

~~~bash
(
  set -euo pipefail
  for pod in fc-ha-0 fc-ha-1 fc-ha-2; do
    echo "$pod"
    redis_uat_ctl exec "$pod" -c redis -- sh -c 'REDISCLI_AUTH="$PASS" redis-cli --raw INFO modules | grep "^module:"'
  done
)
~~~

The loaded versions must match the source before applying any application patch. If restore fails, stop and share the error. Do not remove or unload the source modules and do not manually delete partial restore files.

Run the following blocks in PuTTY, one at a time. Stop on any unexpected error. Keep the original Redis and Service intact.

## 1. Confirm remaining maintenance prerequisites

If the same PuTTY session is open and its variables still work, skip the reconnect block. It is only needed after reconnecting.

~~~bash
cd /media/UAT-Deployments/Redis-CMD
export PATH="/usr/local/bin:$PATH"
CFG=$(sed -n 's/^CFG=//p' "$HOME/.config/fc-ha/UAT.env")
CTX=$(sed -n 's/^CTX=//p' "$HOME/.config/fc-ha/UAT.env")
NS=$(sed -n 's/^NS=//p' "$HOME/.config/fc-ha/UAT.env")
redis_uat_ctl() { /usr/local/bin/kubectl --kubeconfig "${CFG:?}" --context "${CTX:?}" -n "${NS:?}" "$@"; }
SRC=redis-container
SOURCEPOD=$(redis_uat_ctl get pods -l app=redis-server --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
printf '%s\n' "$CTX" "$NS" "$SOURCEPOD"
bash ha.sh UAT pods
bash ha.sh UAT verify
~~~

Confirm the verified UAT identity, one original Redis pod, the original Service endpoint unchanged, three new Running pods on separate workers, three Bound PVCs and three verified messages. The new pods should be 0/2 Ready until startup.

Check the shared application configuration:

~~~bash
redis_uat_ctl get configmap config-redis-ha -o yaml
redis_uat_ctl get secret fc-ha-app -o go-template='{{range $key, $value := .data}}{{printf "%s\n" $key}}{{end}}'
~~~

Expect three Sentinel addresses on port 26379, master and usernames fincore, SSL false, and the Secret key password. Do not display passwords.

Keep your existing patch directory. If PATCHDIR is missing, enter the original path from the patch preparation output.

~~~bash
if [[ -z ${PATCHDIR:-} ]]; then read -r -p 'Existing client-patches directory: ' PATCHDIR; fi
printf '%s\n' "$PATCHDIR"
ls "$PATCHDIR"/*.patch.json | wc -l
~~~

Expect 16. Review the filenames:

~~~bash
for patch in "$PATCHDIR"/*.patch.json; do basename "$patch" .patch.json; done
~~~

Before continuing, confirm:
- Login's actual Java Redis factory supports Spring Boot Sentinel properties. If it manually creates a standalone Lettuce/Jedis factory or reads the custom root redis configuration, resolve that first.
- All Redis consumers are covered, including Gateway, external clients, StatefulSets and jobs. The 16 patches only cover deployments referencing the old config-redis ConfigMap.
- No conflicting Redis URL or cluster configuration, and notification/progress channels match the allowed ACL. Preserve database, serializers, TTLs and key formats.
- UAT network isolation is effective (Redis TCP is unencrypted), and the pre-existing process-status CrashLoopBackOff is understood.

The backup copy has succeeded. Keep that existing RDB private; do not upload any backup directory to GitHub. The latest log shows it was placed inside the project folder; ensure it is excluded from all uploads and keep an approved restricted copy. Only select a new approved backup directory if a fresh copy is needed.

~~~bash
read -r -p 'Enter existing approved backup directory: ' BACKUP_BASE
if [[ $BACKUP_BASE == /* && -d $BACKUP_BASE && -w $BACKUP_BASE ]]; then echo 'Backup directory OK'; else echo 'STOP: select an existing writable absolute directory'; fi
~~~

## 2. Confirm paused traffic and Redis writers

If maintenance is already active, confirm all the following prerequisites remain satisfied. If not, schedule maintenance with the UAT team before restoring. Block new requests, drain active work, pause scheduled jobs, external writers and autoscaling that could restart workloads. Keep the original Redis running. Do not scale Airflow or Redis Vector.

Review autoscalers/jobs and confirm any applicable ones are paused and their original settings recorded.

~~~bash
redis_uat_ctl get hpa,cronjobs
~~~

For the approved 16 patches, save the current desired replica counts before scaling. If workloads were already scaled down, use the agreed pre-maintenance replica counts instead (the saved *.original.json files are a reference). If replicas.tsv already exists, preserve it and inspect it instead of overwriting.

~~~bash
(
  set -euo pipefail
  set -C
  umask 077
  [[ -d $PATCHDIR && $(find "$PATCHDIR" -maxdepth 1 -name '*.patch.json' | wc -l) -eq 16 ]]
  for patch in "$PATCHDIR"/*.patch.json; do
    name=$(basename "$patch" .patch.json)
    replicas=$(redis_uat_ctl get deployment "$name" -o jsonpath='{.spec.replicas}')
    [[ $replicas =~ ^[0-9]+$ ]]
    printf '%s\t%s\n' "$name" "$replicas"
  done > "$PATCHDIR/replicas.tsv"
)
cat "$PATCHDIR/replicas.tsv"
~~~

Check the 16 deployment names and replica counts. Only when the maintenance window is active and the list is approved, scale these applications down.

~~~bash
(
  set -euo pipefail
  [[ $(wc -l < "$PATCHDIR/replicas.tsv") -eq 16 ]]
  while read -r name replicas; do
    redis_uat_ctl scale deployment "$name" --replicas=0
  done < "$PATCHDIR/replicas.tsv"
)
~~~

~~~bash
redis_uat_ctl get pods -o wide
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli CLIENT LIST
~~~

Wait for the old application pods to terminate and confirm no remaining clients can write to the source. Check external clients separately. Do not upload raw CLIENT LIST output to a public repository. If a writer remains or traffic is not drained, stop and resolve it before taking the snapshot.

## 3. Reuse the copied snapshot if it is still current

The latest BGSAVE completed successfully and the copy to fc-ha-0 succeeded. If all Redis writers have remained paused continuously since the snapshot and no newer writes occurred, skip the snapshot and copy commands below and go directly to the restore command in Step 4. Otherwise take a fresh snapshot after pausing every writer, then repeat the copy before restore.

~~~bash
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli INFO replication
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli INFO keyspace
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli LASTSAVE
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli BGSAVE
~~~

Wait a few seconds and check:

~~~bash
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli LASTSAVE
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli INFO persistence
~~~

Continue only if the source is the intended master, LASTSAVE increased, rdb_bgsave_in_progress is 0 and rdb_last_bgsave_status is ok. Keep all writers paused until cutover completes.

## 4. Restore into the new Redis (current checkpoint)

Only repeat the copy block if a fresh snapshot was needed in Step 3. The previous copy succeeded.

~~~bash
(
  set -eu
  umask 077
  [[ $BACKUP_BASE == /* && -d $BACKUP_BASE && -w $BACKUP_BASE ]] || { echo 'STOP: invalid backup directory'; exit 1; }
  [[ $SOURCEPOD == redis-deployment-* && $SOURCEPOD != *$'\n'* ]]
  BACKUP=$(mktemp -d -- "$BACKUP_BASE/redis.XXXXXXXX")
  echo "Backup directory: $BACKUP"
  redis_uat_ctl cp "$SOURCEPOD:/data/dump.rdb" "$BACKUP/frozen.rdb" -c "$SRC"
  test -s "$BACKUP/frozen.rdb"
  redis_uat_ctl cp "$BACKUP/frozen.rdb" fc-ha-0:/data/dump.rdb -c redis --no-preserve
  echo 'Backup copied successfully'
)
~~~

Save the printed backup path privately. Once the copied snapshot is confirmed current, check the target without modifying it:

~~~bash
redis_uat_ctl exec fc-ha-0 -c redis -- sh -c 'test -s /data/dump.rdb && test ! -e /data/seeded && test ! -e /data/release && test ! -e /data/appendonlydir && echo "Ready for restore"'
~~~

If the output is Ready for restore, execute the following command by itself:

~~~bash
bash ha.sh UAT restore
~~~

When the script displays `Type UAT-restore to confirm:`, type `UAT-restore` and press Enter. Do not press Enter on an empty prompt. The previous restore was cancelled because the confirmation was not supplied. Expect **Seed ready**. Compare the restored key counts with the snapshot (some TTL keys may expire naturally). This command validates the RDB and creates persistent AOF data. If restore fails, do not delete any files or rerun blindly.

## 5. Start and verify the new Redis HA

Run this only after Step 4 prints Seed ready. The previous start failed because restore had not created the seeded marker.

~~~bash
bash ha.sh UAT start
~~~

Enter `UAT-start` at the prompt.

~~~bash
bash ha.sh UAT pods
bash ha.sh UAT status
~~~

Expected outcome is all three pods 2/2 Ready, three Sentinels in agreement, one primary, two online replicas, replication and AOF healthy. If discovery has not settled, wait and rerun status. Do not repeat start blindly or run demo/switch in UAT. Keep traffic paused if health checks fail.

## 6. Switch the applications

Apply the reviewed patches while the application deployments are still scaled to zero. If any deployment changed since preparation, inspect it and repeat the dry run before applying. Do not change the old config-redis or redis-service.

~~~bash
(
  set -euo pipefail
  while read -r name replicas; do
    [[ $(redis_uat_ctl get deployment "$name" -o jsonpath='{.spec.replicas}') == 0 ]]
    redis_uat_ctl patch deployment "$name" --type=strategic --patch-file "$PATCHDIR/$name.patch.json" --dry-run=server -o name
  done < "$PATCHDIR/replicas.tsv"
)
~~~

Only if all dry runs pass, apply the patches:

~~~bash
(
  set -euo pipefail
  while read -r name replicas; do
    redis_uat_ctl patch deployment "$name" --type=strategic --patch-file "$PATCHDIR/$name.patch.json"
  done < "$PATCHDIR/replicas.tsv"
)
~~~

Confirm all other identified Redis clients have been reconfigured before resuming them. Restore the saved application replica counts:

~~~bash
(
  set -euo pipefail
  while read -r name replicas; do
    redis_uat_ctl scale deployment "$name" --replicas="$replicas"
  done < "$PATCHDIR/replicas.tsv"
)
~~~

Check rollouts:

~~~bash
(
  set -euo pipefail
  while read -r name replicas; do
    if [[ $replicas -gt 0 ]]; then
      redis_uat_ctl rollout status deployment "$name" --timeout=180s
    fi
  done < "$PATCHDIR/replicas.tsv"
)
~~~

Investigate any failed rollout before reopening traffic. Do not ignore an unexpected failure. Keep the old Redis available but do not allow applications to write to it.

## 7. Final testing and reopen UAT

~~~bash
bash ha.sh UAT status
redis_uat_ctl get pods -o wide
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli CLIENT LIST
~~~

Confirm that the new primary is receiving application traffic and the old Redis has no application writers. Test through approved UAT test access while public traffic is still blocked.

- Existing logged-in session remains valid until its original TTL.
- New login, OTP verification, refresh and logout work.
- Old/revoked tokens are rejected and RBAC checks work.
- Notifications and report/journal progress events are delivered.
- No Redis connectivity, authentication, ACL or timeout errors appear.
- Replication and persistence remain healthy.

After all checks pass, resume the paused jobs, autoscaling and traffic using their saved settings. Monitor the application and Redis logs. Retain the old Redis and the private backup until recovery and retention are approved.

Before repeating in production, perform an approved controlled failover exercise in UAT and verify session/TTL behavior and client reconnect. Redis replication is asynchronous; a failover may interrupt requests or lose recently acknowledged writes.

**Rollback:** before any writes to the new Redis, return all clients to their saved old connection settings. After any writes to the new Redis, keep traffic paused and reconcile the latest data before switching back. A direct switchback can restore revoked sessions. Never delete the old Redis or PVCs as part of rollback.

[Operations and troubleshooting](OPERATIONS.md)
