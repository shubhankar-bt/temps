# UAT Redis HA — remaining steps

**Current checkpoint: 16 application deployment patches applied, desired replica counts restored, and all 16 rollouts reported successful.** All six Redis module versions match the source on every HA pod. Post-rollout HA status passed with one primary, two online replicas, healthy Sentinel quorum and AOF. Both replica offsets caught up in the sampled output.

**ACL channel correction verified on all three Redis instances. New confirmed issue:** User Service starts but its RBAC permission cache warmer fails at PermissionCacheService.refreshRolePermissions (line 50) because Redis denies `KEYS`. Repeated failures open the defaultService circuit breaker. The final processed-role count does not prove successful cache warming. Communication Service recovery is not yet verified; Help Service's old connection also needs investigation. No further restore or application deployment patch loop is required.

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

## 1. START HERE — restore User Service permission warming

The log confirms that existing code calls RedisTemplate.keys(). Allow just `KEYS` for compatibility with the current application. Keep other dangerous commands blocked. This exception applies to the existing shared FinCore ACL user; all its clients can use KEYS. KEYS scans the entire database and can block Redis, so replace this application call with an incremental scan or a role-key index before production, then remove the exception. Do not grant +@dangerous or +@all.

### 1A. Permanent ConfigMap correction

~~~bash
(
  set -euo pipefail
  patch=$(mktemp)
  trap 'rm -f "$patch"' EXIT
  redis_uat_ctl get configmap fc-ha -o json | python3 -c '
import json, sys
cm = json.load(sys.stdin)
script = cm["data"]["start.sh"]
old = "-@dangerous +ping"
new = "-@dangerous +keys +ping"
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

~~~bash
sed -i 's/-@dangerous +ping/-@dangerous +keys +ping/' scripts/start.sh
sh -n scripts/start.sh
grep -Fq -- '-@dangerous +keys +ping' scripts/start.sh && echo 'Local script updated'
~~~

### 1B. Apply the live ACL on all three Redis data pods

~~~bash
(
  set -euo pipefail
  for pod in fc-ha-0 fc-ha-1 fc-ha-2; do
    echo "$pod"
    redis_uat_ctl exec "$pod" -c redis -- sh -ec '
      export REDISCLI_AUTH="$PASS"
      test "$(redis-cli --raw ACL SETUSER fincore +keys)" = OK
      test "$(redis-cli --raw ACL SAVE)" = OK
      test "$(redis-cli --raw ACL DRYRUN fincore KEYS "*")" = OK
      test "$(redis-cli --raw ACL DRYRUN fincore FLUSHALL)" != OK
      echo "KEYS allowed; FLUSHALL blocked"
    '
  done
)
~~~

The dry runs execute no data commands. Expect the same result on all three. Confirm the startup rule projected to each Redis pod:

~~~bash
for pod in fc-ha-0 fc-ha-1 fc-ha-2; do
  echo "$pod"
  redis_uat_ctl exec "$pod" -c redis -- sh -c 'grep -Fq -- "-@dangerous +keys +ping" /scripts/start.sh && echo "Startup rule OK"'
done
~~~

If the projected script is not updated yet, wait and repeat this check. Do not restart Redis.

### 1C. Restart only User Service once during UAT maintenance

This reruns startup cache warming and creates a fresh circuit breaker instance after the ACL fix.

~~~bash
redis_uat_ctl rollout restart deployment/user-deployment
redis_uat_ctl rollout status deployment/user-deployment --timeout=300s
redis_uat_ctl logs deployment/user-deployment --tail=200 | grep -Ei 'Started UserService|CacheWarmer|Cache Warming|Failed to refresh|NOPERM|CallNotPermittedException'
~~~

Wait until cache warming finishes. Confirm no new failed role refresh, permission or circuit breaker errors, and test RBAC with approved known users (including an intentionally unauthorized operation). A Running pod and processed-role count alone are insufficient.

### 1D. Confirm Communication Service recovery

~~~bash
redis_uat_ctl get pods -o wide | grep communication-deployment
redis_uat_ctl logs deployment/communication-deployment --tail=100
bash ha.sh UAT status
~~~

If Communication Service remains in CrashLoopBackOff and you have not yet restarted it following the confirmed channel correction, restart it once in the maintenance window:

~~~bash
redis_uat_ctl rollout restart deployment/communication-deployment
redis_uat_ctl rollout status deployment/communication-deployment --timeout=300s
~~~

Check new logs and verify 1/1 Running with a stable restart count after 60 seconds. If it fails again, inspect the new failure rather than repeatedly restarting.

Share only redacted diagnostic excerpts and permission verification results; do not share raw ACL logs, role/user data, passwords, session data or infrastructure addresses.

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
