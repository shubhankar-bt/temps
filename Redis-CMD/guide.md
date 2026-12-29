# UAT Redis HA — remaining steps

**Current checkpoint: 16 application deployment patches applied, desired replica counts restored, and all 16 rollouts reported successful.** All six Redis module versions match the source on every HA pod. Post-rollout HA status passed with one primary, two online replicas, healthy Sentinel quorum and AOF. Both replica offsets caught up in the sampled output.

**ACL channel correction verified:** the ConfigMap patch succeeded, the local startup script was updated, all three Redis instances passed subscription/publish ACL checks, and all three projected startup scripts contain the new rule. Communication Service remains in CrashLoopBackOff with six prior restarts; it has not yet proven a healthy startup after the ACL fix. The ACL log also reports five earlier denied `KEYS` commands (client IP matched User Service in the previous pod listing). Help Service still has an old Redis connection to investigate. No further Redis ACL channel patch, restore or deployment patch loop is required.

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

## 1. START HERE — restart and verify Communication Service only

The permanent and live channel ACL changes are already verified. Do not repeat the channel patch or restart Redis. The last Communication Service pod listing shows CrashLoopBackOff with six restarts and no new log in the last two minutes. During the approved UAT maintenance window, restart only this application deployment once instead of waiting for its retry backoff.

~~~bash
redis_uat_ctl rollout restart deployment/communication-deployment
redis_uat_ctl rollout status deployment/communication-deployment --timeout=300s
redis_uat_ctl get pods -o wide | grep communication-deployment
redis_uat_ctl logs deployment/communication-deployment --tail=100
~~~

Expect the new pod to finish application startup, remain 1/1 Running, and have no new Redis permission errors. Wait 60 seconds and check its status again.

~~~bash
sleep 60
redis_uat_ctl get pods -o wide | grep communication-deployment
~~~

If the new application pod fails, inspect the latest previous log:

~~~bash
redis_uat_ctl logs deployment/communication-deployment --previous --tail=120
~~~

Do not repeatedly restart it. Share only redacted exception excerpts (no session, OTP, credentials or internal infrastructure details).

Check User Service separately. The earlier Redis ACL log showed five denied KEYS calls; a Ready pod does not establish that cache invalidation works.

~~~bash
redis_uat_ctl logs deployment/user-deployment --since=30m | grep -Ei 'NOPERM|RedisSystemException|RedisCommandExecutionException|permission|cache.evict' | tail -60
bash ha.sh UAT status
~~~

If KEYS is required by existing application code, discuss an explicit compatibility permission before granting it. Prefer incremental SCAN before production, and do not grant all dangerous commands.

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
