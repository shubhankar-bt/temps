# Redis HA in UAT • Linux / PuTTY

**Start here.** Paste one block at a time in the same Bash window. Stop on any error. Blocks A–F leave the existing Redis running and make no persistent cluster changes. Keep the output private.

## Current UAT progress — resume here

**Checkpoint reviewed on 29 December 2026**

- [x] A–D. UAT identity, source pod, image and original Service checked.
- [x] E. Private settings file created with permissions 600.
- [x] F. Server-side dry run passed.
- [x] Step 3. Both password files created, Kubernetes resources installed, three new pods Running on three separate workers, zero restarts, all three 5Gi PVCs Bound, and all three staging verification checks passed.
- [x] Step 4a. Source RDB location and both tar checks completed (operator confirmed).
- [ ] Step 4b. Prepare application connection changes.
- [ ] Steps 5–7. Snapshot, restore, start Redis/Sentinel and migrate applications during maintenance.

**START AGAIN FROM STEP 4b.** Do not repeat password generation, the dry run or installation. The existing Redis pod remains 1/1 Ready in the supplied output, and its Service endpoint is unchanged. The new pods show 0/2 Ready by design while waiting for restore and start. The staging verification confirms required binaries and writable directories; replication, Sentinel quorum and application connectivity have still to be tested after startup.

If using a new PuTTY session, repeat only A–D to restore the shell variables. Then go directly to step 4b.

## 1. Confirm UAT and find the existing Redis

**A. Open the folder and reuse your UAT settings.** This works even if you are already inside Redis-CMD. Use a trusted copy that other users cannot modify. Leave the YAML unchanged.

~~~bash
cd /media/UAT-Deployments/Redis-CMD && pwd
ls ha.sh redis-ha.yaml scripts/ config/linux.env.example
CFG="${KUBECONFIG:-}"
SRC=redis-container
KEYDIR="$HOME/.config/fc-ha/uat-keys"
printf 'Kubeconfig: %s\nNamespace: %s\nStorage class: %s\n' "$CFG" "${NS:-}" "${STORAGE:-}"
~~~

Check the folder and the single absolute UAT kubeconfig path. If either is wrong or missing, stop. If namespace and storage class are already correct, skip the next two prompts. Otherwise paste each line separately and enter the approved UAT value when asked.

~~~bash
read -r -p 'UAT namespace: ' NS
~~~

~~~bash
read -r -p 'UAT storage class: ' STORAGE
~~~

**B. Use kubectl directly.** No shell shortcuts are required.

~~~bash
CTX=$(/usr/local/bin/kubectl --kubeconfig "${CFG:?Missing UAT kubeconfig}" config current-context)
redis_uat_ctl() {
  /usr/local/bin/kubectl --kubeconfig "${CFG:?}" --context "${CTX:?}" -n "${NS:?}" "$@"
}
printf 'Context: %s\n' "$CTX"
~~~

Continue only if the context matches UAT.

**C. Find the source pod and image automatically.**

~~~bash
API=$(redis_uat_ctl config view --minify -o jsonpath='{.clusters[0].cluster.server}')
NSUID=$(redis_uat_ctl get namespace "$NS" -o jsonpath='{.metadata.uid}')
SOURCEPOD=$(redis_uat_ctl get pods -l app=redis-server --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
IMAGE=$(redis_uat_ctl get pod "${SOURCEPOD:?Missing source pod}" -o jsonpath='{.status.containerStatuses[?(@.name=="redis-container")].imageID}')
~~~

**D. Verify the target before saving.**

~~~bash
printf '%s\n' "CFG=$CFG" "CTX=$CTX" "API=$API" "NS=$NS" "NSUID=$NSUID" "STORAGE=$STORAGE" "SOURCEPOD=$SOURCEPOD" "IMAGE=$IMAGE"
redis_uat_ctl get pods -l app=redis-server -o wide
redis_uat_ctl get endpointslices -l kubernetes.io/service-name=redis-service -o wide
~~~

All values must be present. Compare the context, API, namespace, UID and storage class with your UAT records. The Service must point only to the single Ready `redis-deployment-…` pod. Exclude Airflow and vector Redis. If a command hangs, press Ctrl+C and stop.

## 2. Save the private settings and run the dry run

### E. Create the private UAT.env (completed in UAT)

If you are inside Vim, press Esc, type `:q!` and press Enter to return to the shell. If you already see the Linux prompt, skip this.

First check the variables from A–D.

~~~bash
printf '%s\n' "CTX=${CTX:-}" "NS=${NS:-}" "STORAGE=${STORAGE:-}" "SOURCEPOD=${SOURCEPOD:-}"
~~~

If any value is blank or no longer matches UAT, repeat A–D before continuing.

**Copy the full block below directly into the PuTTY terminal, including the opening and closing parentheses.** Do not paste it into Vim. It automatically creates the real private file at `$HOME/.config/fc-ha/UAT.env`. Do not upload that file to GitHub.

~~~bash
(
  set -euC
  umask 077
  [[ $CFG == /* && -f $CFG && -r $CFG && -n $CTX && $API == https://* && -n $NS && -n $NSUID && -n $STORAGE ]] || { echo 'STOP: check UAT settings'; exit 1; }
  [[ $SOURCEPOD == redis-deployment-* && $SOURCEPOD != *$'\n'* ]] || { echo 'STOP: expected one standalone pod'; exit 1; }
  [[ $IMAGE =~ ^[[:alnum:]_.:/-]+@sha256:[a-f0-9]{64}$ ]] || { echo 'STOP: missing full image digest'; exit 1; }
  mkdir -p "$KEYDIR" || exit 1
  printf '%s\n' "CFG=$CFG" "CTX=$CTX" "API=$API" "NS=$NS" "NSUID=$NSUID" "IMAGE=$IMAGE" "STORAGE=$STORAGE" "KEYDIR=$KEYDIR" "TLS=off" > "$HOME/.config/fc-ha/UAT.env" || exit 1
  echo "Private UAT.env created successfully"
)
~~~

Expected output: `Private UAT.env created successfully`. If the private file already exists, the block refuses to overwrite it. Compare it privately with block D and [the template](config/linux.env.example) before proceeding.

Confirm the correct file exists. This prints its permissions and path, without displaying its contents.

~~~bash
ls -l "$HOME/.config/fc-ha/UAT.env"
~~~

Expect a regular file with permissions `-rw-------`.

### F. Run the dry run

Use the same kubectl installation confirmed in block B.

~~~bash
export PATH="/usr/local/bin:$PATH"
bash ha.sh UAT check
~~~

**Pause here.** Continue to step 3 only after seeing **Dry run passed** and confirming worker capacity, storage and quotas. If HA is already installed, skip this dry run and use `bash ha.sh UAT pods` instead.

## 3. Prepare passwords and install (completed in UAT)

No certificates are needed. Traffic is unencrypted. Confirm network isolation before using session data. Use two approved secrets or, if local generation is allowed, run once:

~~~bash
(
  set -euo pipefail
  set -C
  umask 077
  cd "$KEYDIR"
  for name in admin app; do
    openssl rand -hex 32 | tr -d '\n' > "$name.txt"
  done
  wc -c admin.txt app.txt
)
~~~

Expect **64 bytes each**. Keep recovery copies in the approved secret store. Never share the files.

~~~bash
bash ha.sh UAT install
~~~

Type `UAT-install` when prompted. Run the next command until the three new pods are Running on separate workers and all three PVCs are Bound.

~~~bash
bash ha.sh UAT pods
~~~

**0/2 Ready is expected before restore.** Verify the old Service still points only to the original pod.

~~~bash
bash ha.sh UAT verify
~~~

Expect **three verified messages**. If installation stops, inspect [troubleshooting](OPERATIONS.md). Do not delete volumes or rerun install blindly.

## 4. Prepare the application changes

### 4a. Backup prerequisites (completed in UAT)

**Do not deploy application changes yet.** First run these read-only commands in the same PuTTY session. If variables or the function are missing, repeat A–D.

~~~bash
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli CONFIG GET dir dbfilename
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- tar --help >/dev/null && echo 'Source tar OK'
redis_uat_ctl exec fc-ha-0 -c redis -- tar --help >/dev/null && echo 'Target tar OK'
~~~

Expect `/data`, `dump.rdb` and both tar OK messages. Stop on any error.

### 4b. START HERE — switch the application connection settings

For a Spring Boot 3.3 application that uses the auto-configured RedisConnectionFactory, you can change its Kubernetes Deployment YAML without rebuilding the application. Work on a copy of the existing YAML in your approved deployment directory. Do not apply it yet.

**Change 1:** Add the label to the existing pod template labels under `spec.template.metadata.labels`. Preserve all other labels, especially selectors.

~~~yaml
fc-ha-client: "true"
~~~

**Change 2:** Add the following entries to the application container's existing `env:` list. Keep the namespace entry before the Sentinel nodes entry. Merge into the existing list and avoid duplicate names.

~~~yaml
- name: FC_HA_NAMESPACE
  valueFrom:
    fieldRef:
      fieldPath: metadata.namespace
- name: SPRING_DATA_REDIS_SENTINEL_MASTER
  value: "fincore"
- name: SPRING_DATA_REDIS_SENTINEL_NODES
  value: "fc-ha-0.fc-ha.$(FC_HA_NAMESPACE).svc.cluster.local:26379,fc-ha-1.fc-ha.$(FC_HA_NAMESPACE).svc.cluster.local:26379,fc-ha-2.fc-ha.$(FC_HA_NAMESPACE).svc.cluster.local:26379"
- name: SPRING_DATA_REDIS_USERNAME
  value: "fincore"
- name: SPRING_DATA_REDIS_PASSWORD
  valueFrom:
    secretKeyRef:
      name: fc-ha-app
      key: password
- name: SPRING_DATA_REDIS_SENTINEL_USERNAME
  value: "fincore"
- name: SPRING_DATA_REDIS_SENTINEL_PASSWORD
  valueFrom:
    secretKeyRef:
      name: fc-ha-app
      key: password
- name: SPRING_DATA_REDIS_SSL_ENABLED
  value: "false"
~~~

The existing Kubernetes Secret supplies both passwords. No password needs to be copied manually. Remove obsolete standalone connection overrides from the prepared configuration, especially `SPRING_DATA_REDIS_URL` or `spring.data.redis.url`. Preserve the database index, TTLs, key prefixes, serializers, client library and pool settings.

This environment-variable approach is an alternative to adding [application-redis-ha.yml](app/application-redis-ha.yml) and activating the redis-ha profile with [client-fragment.yaml](app/client-fragment.yaml). Use one approach. If you already prepared the profile method, keep it.

**Check Java code before deciding whether a rebuild is needed.**

- A RedisTemplate, ReactiveStringRedisTemplate or cache manager that receives a Spring-managed connection factory can usually stay unchanged.
- If the application explicitly creates a LettuceConnectionFactory or JedisConnectionFactory using RedisStandaloneConfiguration, it must support Sentinel configuration as well. The environment variables alone cannot change that custom connection factory.
- Check the Login Service's actual Redis configuration, Gateway and every FinCore Redis consumer. The reviewed common-utilities RedisConfig injects the existing RedisConnectionFactory, so that class itself does not need changing. Confirm the version deployed in UAT.
- Validate Pub/Sub channel permissions, the client's Sentinel authentication and network-policy access. For clients outside the Redis namespace, additional approved network-policy access is required.

Save the original deployment settings and replica counts for rollback. Test the prepared client settings in an isolated environment where possible. Keep the existing production and UAT application connections unchanged until the maintenance cutover.

**STOP HERE until maintenance.** If you reconnect to PuTTY, repeat only blocks A–D in step 1. Recheck the original pod and Service. Do not repeat installation.

## 5. During maintenance, take a final snapshot

Block new requests, drain active work and pause every Redis writer, including jobs and autoscaling that could restart writers. Keep the old Redis up. Verify the source is the intended primary and has enough disk and memory for a snapshot.

~~~bash
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli INFO replication
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli INFO keyspace
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli LASTSAVE
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli BGSAVE
~~~

Wait for the save to finish, then check:

~~~bash
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli LASTSAVE
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli INFO persistence
~~~

Continue only if LASTSAVE increased, `rdb_bgsave_in_progress:0` and `rdb_last_bgsave_status:ok`.

## 6. Copy, restore and start

Replace `/approved/encrypted/path` with your restricted encrypted backup directory. Keep it outside the project.

~~~bash
(
  set -eu
  umask 077
  BACKUP=$(mktemp -d /approved/encrypted/path/redis.XXXXXXXX)
  echo "Backup directory: $BACKUP"
  redis_uat_ctl cp "$SOURCEPOD:/data/dump.rdb" "$BACKUP/frozen.rdb" -c "$SRC"
  test -s "$BACKUP/frozen.rdb"
  redis_uat_ctl cp "$BACKUP/frozen.rdb" fc-ha-0:/data/dump.rdb -c redis --no-preserve
  bash ha.sh UAT restore
)
~~~

Type `UAT-restore`. Require **Seed ready**. Compare key counts with step 5, allowing for keys that expired. Only then run:

~~~bash
bash ha.sh UAT start
~~~

Type `UAT-start`. After startup, check:

~~~bash
bash ha.sh UAT pods
bash ha.sh UAT status
~~~

Expect three **2/2 Ready** pods, one primary and two online replicas. Allow a minute for discovery and retry status only. Verify replication offsets catch up and a known test session still has its remaining TTL. Do not run `demo` or `switch` in UAT.

## 7. Move the applications and reopen UAT

Keep traffic paused. Deploy all the prepared application changes from step 4 together. Confirm no clients still write to the old Redis. Test an existing session, new login, OTP, logout, old-token rejection, permissions and notifications. Resume jobs and traffic only after checks pass.

**Rollback:** before any writes to the new Redis, you can restore the old client settings. After any new writes, keep traffic paused and reconcile the latest data first. Switching straight back can restore revoked sessions. Keep the original deployment and backup until recovery is verified.

[Operations and troubleshooting](OPERATIONS.md) · [Windows guide](guide-windows.md)
