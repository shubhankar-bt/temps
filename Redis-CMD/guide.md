# UAT Redis HA — remaining steps

**Current checkpoint: 16 application deployment patches applied, desired replica counts restored, and all 16 rollouts reported successful.** All six Redis module versions match the source on every HA pod. Post-rollout HA status passed with one primary, two online replicas, healthy Sentinel quorum and AOF. Both replica offsets caught up in the sampled output.

**Latest verified checkpoint:** all Redis HA pods are Ready, both replicas caught up at the sampled offsets and the full HA health check passed. All 16 migrated application pods are Running with zero restarts in the current listing, including the new Communication and User Service pods. New Redis has 74 keys, 36 expiring, 18 client connections and 5 Pub/Sub clients; old Redis has 58 keys and only one non-local observed connection, from Help Service (idle for several days). Help Service explicitly uses standalone Spring Data Redis host/port environment variables and was not covered by the 16 patches. The operator has confirmed User Service cache warming, functional login and session testing, and OTP through Communication Service passed. The live/persistent KEYS rule still needs explicit evidence on all three pods. No further restore or blanket patch loop is required.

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

## 1. START HERE — confirm User Service and KEYS correction

Communication Service is now 1/1 Running, zero restarts after 11 minutes in the supplied output. User Service is also 1/1 Running with zero restarts, and its cache warming has been confirmed by the operator. Do not restart either service again unless a specific issue is found.

~~~bash
for pod in fc-ha-0 fc-ha-1 fc-ha-2; do
  echo "$pod"
  redis_uat_ctl exec "$pod" -c redis -- sh -ec '
    export REDISCLI_AUTH="$PASS"
    test "$(redis-cli --raw ACL DRYRUN fincore KEYS "*")" = OK
    test "$(redis-cli --raw ACL DRYRUN fincore FLUSHALL)" != OK
    grep -Fq -- "-@dangerous +keys +ping" /scripts/start.sh
    echo "KEYS allowed; FLUSHALL blocked; startup rule OK"
  '
done
~~~

~~~bash
redis_uat_ctl logs deployment/user-deployment | grep -Ei 'Started UserService|CacheWarmer|Cache Warming|Failed to refresh|NOPERM|CallNotPermittedException' | tail -40
~~~

Expect the permission check on all three. Cache warming is already confirmed; do not restart User Service merely to repeat it. If any permission check fails, stop and revisit the prior KEYS ACL correction (GitHub commit c1acce07c69fd6ac35d42f05dfb7e4b86c0eadc2 contains the exact change instructions). Do not restart Redis. Test actual RBAC with allowed and denied operations. The KEYS exception is a compatibility measure; replace the application call with incremental SCAN or a role-key index before production, then remove the exception.

## 2. Migrate the remaining Help Service

The current Help Service container explicitly sets standalone host and port. It still has a connection to original Redis. Verify its actual Java factory uses Spring Boot Sentinel auto-configuration or otherwise supports the new Sentinel settings before applying this patch. If it constructs a standalone factory manually, update that code first; do not assume environment changes alone are sufficient.

Check the existing shared configuration and Secret key names only:

~~~bash
redis_uat_ctl get configmap config-redis-ha -o go-template='{{range $key, $value := .data}}{{printf "%s\n" $key}}{{end}}'
redis_uat_ctl get secret fc-ha-app -o go-template='{{range $key, $value := .data}}{{printf "%s\n" $key}}{{end}}'
~~~

Confirm the five SPRING_DATA_REDIS configuration keys in the patch below exist and the Secret contains password. Keep traffic blocked and confirm Help Service has no in-flight work. The following creates a private backup and a strategic patch for Help Service only; it keeps existing client type, profile, other settings, and desired replica count. It removes the standalone host/port references and supplies the same Sentinel configuration and network-policy client label as the 16 migrated applications.

~~~bash
umask 077
HELP_PATCHDIR=$(mktemp -d "$HOME/.config/fc-ha/help-patch.XXXXXX")
redis_uat_ctl get deployment help-service-deployment -o json > "$HELP_PATCHDIR/original.json"
cat > "$HELP_PATCHDIR/sentinel.patch.yaml" <<'YAML'
spec:
  template:
    metadata:
      labels:
        fc-ha-client: "true"
    spec:
      containers:
      - name: help-service-container
        env:
        - name: SPRING_DATA_REDIS_HOST
          $patch: delete
        - name: SPRING_DATA_REDIS_PORT
          $patch: delete
        - name: SPRING_DATA_REDIS_SENTINEL_MASTER
          valueFrom:
            configMapKeyRef:
              name: config-redis-ha
              key: SPRING_DATA_REDIS_SENTINEL_MASTER
        - name: SPRING_DATA_REDIS_SENTINEL_NODES
          valueFrom:
            configMapKeyRef:
              name: config-redis-ha
              key: SPRING_DATA_REDIS_SENTINEL_NODES
        - name: SPRING_DATA_REDIS_USERNAME
          valueFrom:
            configMapKeyRef:
              name: config-redis-ha
              key: SPRING_DATA_REDIS_USERNAME
        - name: SPRING_DATA_REDIS_SENTINEL_USERNAME
          valueFrom:
            configMapKeyRef:
              name: config-redis-ha
              key: SPRING_DATA_REDIS_SENTINEL_USERNAME
        - name: SPRING_DATA_REDIS_SSL_ENABLED
          valueFrom:
            configMapKeyRef:
              name: config-redis-ha
              key: SPRING_DATA_REDIS_SSL_ENABLED
        - name: SPRING_DATA_REDIS_PASSWORD
          valueFrom:
            secretKeyRef:
              name: fc-ha-app
              key: password
        - name: SPRING_DATA_REDIS_SENTINEL_PASSWORD
          valueFrom:
            secretKeyRef:
              name: fc-ha-app
              key: password
YAML
redis_uat_ctl patch deployment help-service-deployment --type=strategic --patch-file "$HELP_PATCHDIR/sentinel.patch.yaml" --dry-run=server -o name
~~~

If the backup or dry run fails, stop. Check the five ConfigMap keys and approved client configuration before applying. Preserve the backup privately; never upload it. No other workload is changed.

~~~bash
redis_uat_ctl patch deployment help-service-deployment --type=strategic --patch-file "$HELP_PATCHDIR/sentinel.patch.yaml"
redis_uat_ctl rollout status deployment help-service-deployment --timeout=300s
redis_uat_ctl get pods -o wide | grep help-service
~~~

Verify the new Help Service logs and exercise an actual Redis-dependent Help Service operation. Confirm the new pod uses HA, not another Redis or localhost. Inspect original Redis clients locally:

~~~bash
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli CLIENT LIST
~~~

Expect the previous Help Service connection to be gone after old pod termination. A local administrative connection is normal. Check Gateway, external clients and jobs too; do not upload raw CLIENT LIST. Do not change Airflow Redis or Redis Vector.

## 3. Confirm application connections and overall health

After resolving the above issues, verify all three HA pods and deployed applications remain Ready.

~~~bash
bash ha.sh UAT status
redis_uat_ctl get pods -o wide
redis_uat_ctl exec fc-ha-0 -c redis -- sh -c 'REDISCLI_AUTH="$PASS" redis-cli --raw INFO clients'
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli INFO clients
~~~

The INFO clients counts alone do not prove all applications use Sentinel. Verify actual connections on the current primary and the old Redis locally, and verify the application-specific factory/configuration. Check logs for Redis connection, timeout, authentication, ACL or READONLY errors. Confirm the old source was frozen throughout the original migration or resolve any divergence. Do not share raw client information.

## 4. Remaining functional checks before reopening UAT

The operator has confirmed functional login, session testing, OTP via Communication Service and User Service cache warming. No need to repeat those completed tests immediately; retain their approved test evidence. Verify refresh and logout if not already covered.
- Revoked/expired tokens are rejected and RBAC works.
- Communication, notifications and report/journal progress events work.
- All application pods stay healthy and both replicas remain online.
- No FinCore writers remain connected to the old Redis.

After the tests pass, resume paused jobs, autoscaling and traffic using their saved settings. Keep the original Redis and private backup under the approved retention procedure.

## 5. Synchronize the application deployment manifests

Use [application-manifest.md](application-manifest.md) for the exact seven environment variable entries, required pod label, affected deployment list and manual-release verification steps.

The 16 application resources were patched live with kubectl. Their original deployment YAML files were not edited. Before the next release, update the authoritative manifests/build deployment templates with the corresponding Sentinel environment references and network-policy label, preserving other environment variables and deployment settings. Reference the shared ConfigMap and Secret; never embed actual passwords or commit private deployment backups. Compare the intended pod template against live configuration and use server dry run before redeploying. The live changes survive pod recreation, but a later deployment pipeline can override them. Include Help Service after its migration is confirmed.

## 6. Controlled UAT failover test (before production)

Schedule a separate approved test of automatic Sentinel promotion and application reconnection with a test user, using the same HA status checks before and after. Do not use the DEV-only demo or switch commands in UAT. Verify the existing session, new login and logout during/after failover. Redis replication is asynchronous: a failover may temporarily interrupt requests or lose recently acknowledged writes. Do not declare production readiness until this test passes.

**Recovery:** If any clients have written to the HA Redis, direct rollback to the original Redis risks losing new data or restoring revoked sessions. Pause traffic and reconcile the latest data before any switchback. Never delete the original Redis or its backups, or overwrite HA PVCs as a troubleshooting step.

[Operations and troubleshooting](OPERATIONS.md)
