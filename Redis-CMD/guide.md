# UAT Redis HA — remaining steps

**Current checkpoint: 16 application deployment patches applied, desired replica counts restored, and all 16 rollouts reported successful.** All six Redis module versions match the source on every HA pod. Post-rollout HA status passed with one primary, two online replicas, healthy Sentinel quorum and AOF. Both replica offsets caught up in the sampled output.

**Outstanding issues:** Communication Service's subscription to `fincore_cache_evict_topic` is denied by Redis ACL. The ACL log also reports five denied `KEYS` commands (client IP matched User Service in the previous pod list); investigate separately, since `KEYS` is deliberately blocked. Help Service still has an old Redis connection. No further installation, restore or deployment patch loop is required.

Keep UAT traffic blocked until the outstanding issues and session integrity checks are resolved. The evidence does not establish whether all old Redis writers were paused continuously from snapshot creation to cutover. If old writes occurred after the snapshot, or both systems received writes, retain both datasets and coordinate reconciliation before reopening traffic. Never reseed or switch back blindly now that applications have started against the new configuration.

If your PuTTY session is unchanged, skip this reconnect block. Otherwise re-establish the verified UAT environment:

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

## 1. START HERE — fix the confirmed cache eviction channel

The ACL log confirms that Communication Service cannot subscribe to `fincore_cache_evict_topic`. The GitHub startup script has been corrected. Apply the same exact channel rule to the live UAT startup ConfigMap and all three Redis data pods. Do not restart Redis or grant all channel permissions.

### 1A. Save the permanent rule in the live ConfigMap

Run in the existing PuTTY session. This changes only the start.sh key of the current ConfigMap, preserving all of its other scripts and existing settings.

~~~bash
(
  set -euo pipefail
  patch=$(mktemp)
  trap 'rm -f "$patch"' EXIT
  redis_uat_ctl get configmap fc-ha -o json | python3 -c '
import json, sys
cm = json.load(sys.stdin)
script = cm["data"]["start.sh"]
old = "&notifications:progress -@all"
new = "&notifications:progress &fincore_cache_evict_topic -@all"
if script.count(new) == 1:
    pass
elif script.count(old) == 1 and new not in script:
    script = script.replace(old, new)
else:
    sys.exit("Unexpected ACL rule: stop and inspect")
print(json.dumps({"metadata":{"resourceVersion":cm["metadata"]["resourceVersion"]},"data":{"start.sh":script}}))
' > "$patch"
  redis_uat_ctl patch configmap fc-ha --type=merge --patch-file "$patch" --dry-run=server -o name
  redis_uat_ctl patch configmap fc-ha --type=merge --patch-file "$patch"
)
~~~

Keep the downloaded local startup script consistent with the corrected GitHub version:

~~~bash
sed -i 's/&notifications:progress -@all/\&notifications:progress \&fincore_cache_evict_topic -@all/' scripts/start.sh
sh -n scripts/start.sh
grep -Fq '&fincore_cache_evict_topic' scripts/start.sh && echo 'Local script updated'
~~~

### 1B. Fix the live Redis ACL on every instance

~~~bash
(
  set -euo pipefail
  for pod in fc-ha-0 fc-ha-1 fc-ha-2; do
    echo "$pod"
    redis_uat_ctl exec "$pod" -c redis -- sh -ec '
      export REDISCLI_AUTH="$PASS"
      test "$(redis-cli --raw ACL SETUSER fincore "&fincore_cache_evict_topic")" = OK
      test "$(redis-cli --raw ACL SAVE)" = OK
      test "$(redis-cli --raw ACL DRYRUN fincore SUBSCRIBE fincore_cache_evict_topic)" = OK
      test "$(redis-cli --raw ACL DRYRUN fincore PUBLISH fincore_cache_evict_topic test)" = OK
      echo "Subscription and publish permission OK"
    '
  done
)
~~~

Expect permission OK on all three. The dry runs do not publish a message. No passwords are printed. The startup ConfigMap is the durable source of the ACL on restart; wait until its updated script is projected to all pods:

~~~bash
for pod in fc-ha-0 fc-ha-1 fc-ha-2; do
  echo "$pod"
  redis_uat_ctl exec "$pod" -c redis -- sh -c 'grep -Fq "&fincore_cache_evict_topic" /scripts/start.sh && echo "Startup rule OK"'
done
~~~

If a pod does not show Startup rule OK yet, wait for the ConfigMap projection and repeat this read-only check. Do not recreate pods to force it.

### 1C. Check Communication Service and User Service

Allow the existing Communication Service pod to retry automatically.

~~~bash
redis_uat_ctl get pods -o wide | grep communication-deployment
redis_uat_ctl logs deployment/communication-deployment --since=2m --tail=100
~~~

Wait until the service finishes startup. Repeat the pod check after 60 seconds; Ready must remain 1/1 and restart count must stop increasing. If it still fails, inspect the latest exception rather than repeatedly restarting it.

Check the User Service separately. The ACL log shows the `KEYS` command was denied, and the previous pod IP matched User Service. A Running pod does not establish that its cache invalidation works.

~~~bash
redis_uat_ctl logs deployment/user-deployment --since=30m | grep -Ei 'NOPERM|RedisSystemException|RedisCommandExecutionException|permission|cache.evict' | tail -60
bash ha.sh UAT status
~~~

If `KEYS` is required by existing application code, discuss a narrowly scoped explicit compatibility permission before granting it; `KEYS` may block Redis while scanning a large keyspace. Prefer converting the application to incremental SCAN before production. Do not grant all dangerous commands.

Share only redacted error excerpts and the three permission checks. Do not upload raw ACL logs, credentials, tokens, session data or internal infrastructure details.

## 2. Check Help Service and old Redis users

~~~bash
redis_uat_ctl get pods -o wide | grep help-service
redis_uat_ctl get deployment help-service-deployment -o jsonpath='{range .spec.template.spec.containers[*]}{"Container: "}{.name}{"\n"}{range .envFrom[*]}{"ConfigMap: "}{.configMapRef.name}{" Secret: "}{.secretRef.name}{"\n"}{end}{range .env[*]}{.name}{"\n"}{end}{end}'
~~~

This prints references and environment variable names, not values. Review the Help Service Redis connection configuration and its actual factory before preparing a separate patch if needed. Do not change the old shared Redis Service or ConfigMap. Check Gateway, external clients and jobs too.

~~~bash
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli CLIENT LIST
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli INFO keyspace
~~~

Inspect the client addresses locally against the pod list. The observed Help Service connection was idle for several days, so it does not by itself establish an active write or data divergence. Do not upload raw CLIENT LIST output. Confirm all FinCore consumers are routed to the same authoritative Redis before reopening traffic. Airflow Redis and Redis Vector are separate systems and must not be altered.

## 3. Confirm application connections and overall health

After resolving the above issues, verify all three HA pods and deployed applications remain Ready.

~~~bash
bash ha.sh UAT status
redis_uat_ctl get pods -o wide
redis_uat_ctl exec fc-ha-0 -c redis -- sh -c 'REDISCLI_AUTH="$PASS" redis-cli --raw INFO clients'
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli INFO clients
~~~

The INFO clients counts alone do not prove all applications use Sentinel. Verify actual connections on the current primary and the old Redis locally, and verify the application-specific factory/configuration. Check logs for Redis connection, timeout, authentication, ACL or READONLY errors. Confirm the old source was frozen throughout the original migration or resolve any divergence. Do not share raw client information.

## 4. Test FinCore before reopening UAT

- An existing logged-in session from before migration remains valid within its original TTL.
- New login, MFA/OTP, refresh and logout succeed.
- Revoked/expired tokens are rejected and RBAC works.
- Communication, notifications and report/journal progress events work.
- All application pods stay healthy and both replicas remain online.
- No FinCore writers remain connected to the old Redis.

After the tests pass, resume paused jobs, autoscaling and traffic using their saved settings. Keep the original Redis and private backup under the approved retention procedure.

## 5. Controlled UAT failover test (before production)

Schedule a separate approved test of automatic Sentinel promotion and application reconnection with a test user, using the same HA status checks before and after. Do not use the DEV-only demo or switch commands in UAT. Verify the existing session, new login and logout during/after failover. Redis replication is asynchronous: a failover may temporarily interrupt requests or lose recently acknowledged writes. Do not declare production readiness until this test passes.

**Recovery:** If any clients have written to the HA Redis, direct rollback to the original Redis risks losing new data or restoring revoked sessions. Pause traffic and reconcile the latest data before any switchback. Never delete the original Redis or its backups, or overwrite HA PVCs as a troubleshooting step.

[Operations and troubleshooting](OPERATIONS.md)
