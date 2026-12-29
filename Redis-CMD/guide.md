# UAT Redis HA — remaining steps

**Start here.** The three HA pods, their PVCs, the ACL update and all 16 application patch dry runs are complete. The source BGSAVE and backup copy into fc-ha-0 succeeded. Restore failed while loading the RDB because Redis Stack modules were not configured. The corrected module scripts, ConfigMap and staged pod recreation are complete. The latest restore was again cancelled because the confirmation was blank. The RDB has not yet been restored. No new Redis primary is active yet.

## START HERE — restore with Redis Stack modules

The module correction and staged pod recreation are complete. All three replacement pods are Running on separate workers, zero restarts, all three PVCs Bound, and all three verification messages passed. The original Service endpoint is unchanged. The RDB is present on fc-ha-0 and no seed or release marker was found.

Before restoring, confirm the maintenance and client checks below. The copied RDB is usable only if all Redis writers have remained paused since the snapshot. If any writes resumed, follow Steps 2–4 to pause, take a fresh snapshot and copy it again. No need to reinstall, reapply the ConfigMap or delete pods again.

If the backup is current and all writers remain paused, go directly to Step 4 restore:

~~~bash
printf '%s\n' 'UAT-restore' | bash ha.sh UAT restore
~~~

This command supplies the explicit UAT-restore confirmation itself. Wait for **Seed ready**. Only then continue to Step 5. If restore fails, share the error and do not retry blindly.

### After successful restore and startup — verify module versions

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

Do not run the module INFO command before successful restore and startup. Connection refused at this stage only means Redis is not listening yet. The loaded versions must match the source before applying any application patch. If restore fails, stop and share the error. Do not remove or unload the source modules and do not manually delete partial restore files.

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
printf '%s\n' 'UAT-restore' | bash ha.sh UAT restore
~~~

The command supplies the explicit UAT-restore confirmation itself, avoiding the blank confirmation that cancelled the earlier attempt. Expect **Seed ready**. Compare the restored key counts with the snapshot (some TTL keys may expire naturally). This command validates the RDB and creates persistent AOF data. If restore fails, do not delete any files or rerun blindly.

## 5. Start and verify the new Redis HA

Run this only after Step 4 prints Seed ready. The previous start failed because restore had not created the seeded marker.

~~~bash
printf '%s\n' 'UAT-start' | bash ha.sh UAT start
~~~

This command supplies the UAT-start confirmation explicitly. Run it only after Seed ready.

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
