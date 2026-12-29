# UAT Redis HA — final steps

**Current checkpoint: Redis HA startup completed.** The module-compatible restore succeeded. All six modules loaded, the RDB checksum passed, 58 keys loaded from 77 saved keys (19 had already expired), and AOF rewrite completed successfully. All three HA pods satisfied the Kubernetes Ready condition after startup. The Sentinel quorum, connected replicas, module versions and persistence still require final status verification. No need to repeat installation, module correction, pod recreation, backup copy, restore or startup.

**Before application cutover:** the source must have remained authoritative with all writers continuously paused since the copied snapshot. If any source writes resumed, stop before applying application patches and arrange a safe data refresh while preserving the backup and original Redis. Do not overwrite the running HA data or delete PVCs. A successful restore does not prove the snapshot is current.

A warning about RedisAI API was logged but RedisGears loaded successfully; the source module inventory did not include RedisAI. RedisJSON's defragmentation warning was non-fatal. Verify the six module versions after permanent startup.

Run the following in PuTTY one block at a time. First go directly to Step 3 for read-only HA health verification, then complete any outstanding application and maintenance prerequisites in Steps 1–2 before Step 4.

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
~~~

Confirm the verified UAT identity, one original Redis pod, the original Service endpoint unchanged, three new Running pods on separate workers and three Bound PVCs. The new pods should be 2/2 Ready now. The pre-start verify command is no longer applicable.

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

The backup and restore succeeded. Keep the existing RDB private, outside any GitHub upload scope, and retain an approved restricted copy.

## 2. Confirm paused traffic and Redis writers (if not already verified)

If maintenance is already active, confirm all the following prerequisites remain satisfied. If not, stop and arrange maintenance and a fresh staged seed before cutover. Block new requests, drain active work, pause scheduled jobs, external writers and autoscaling that could restart workloads. Keep the original Redis running. Do not scale Airflow or Redis Vector.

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

Wait for the old application pods to terminate and confirm no remaining clients can write to the source. Check external clients separately. Do not upload raw CLIENT LIST output to a public repository. If a writer remained active after the original snapshot, stop before application cutover. The restored data may be stale. A fresh staged seed is required.

## 3. START HERE — verify the running Redis HA

Startup succeeded and all three Ready conditions were met. Do not rerun start or restore. Run:

~~~bash
bash ha.sh UAT pods
bash ha.sh UAT status
~~~

Expected outcome is all three pods 2/2 Ready, three Sentinels in agreement, one primary, two online replicas, replication and AOF healthy. If discovery has not settled, wait and rerun status. Do not repeat start blindly or run demo/switch in UAT. Keep traffic paused if health checks fail.

Verify the loaded modules on each Redis data pod:

~~~bash
(
  set -euo pipefail
  for pod in fc-ha-0 fc-ha-1 fc-ha-2; do
    echo "$pod"
    redis_uat_ctl exec "$pod" -c redis -- sh -c 'REDISCLI_AUTH="$PASS" redis-cli --raw INFO modules | grep "^module:"'
  done
)
~~~

Each pod must report RedisCompat, search, timeseries, ReJSON, bf and redisgears_2 at the same versions as the source before applying the application patches.

## 4. Switch the applications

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

## 5. Final testing and reopen UAT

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
