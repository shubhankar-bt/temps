# Redis HA in UAT • PuTTY

## Start here • five read-only checks

Run **one command at a time** in PuTTY. Wait for the prompt to return. These checks do not change Redis. Keep internal values and shortcut definitions out of public posts.

**1. Check the kubeconfig path**

~~~bash
echo "$KUBECONFIG"
~~~

**2. List Redis pods in UAT**

Enter your verified UAT namespace when prompted. Run the second command separately.

~~~bash
read -r -p 'UAT namespace: ' NS
~~~

~~~bash
kc get pods -n "${NS:?Enter the UAT namespace first}" | grep redis
~~~

**3. Check the API URL**

~~~bash
kc config view --minify -o jsonpath='{.clusters[0].cluster.server}{"\n"}'
~~~

**4. Check the namespace UID**

~~~bash
kc get namespace "${NS:?Enter the UAT namespace first}" -o jsonpath='{.metadata.uid}{"\n"}'
~~~

**5. Inspect your shell shortcuts**

~~~bash
type k
type kc
type kubectl
~~~

If a command hangs, press Ctrl+C once and note which command stalled. If `kc` is unavailable, skip to check 5. An undefined `k` is fine. If the API or UID is missing, or the target is uncertain, stop before installation. The steps below use `redis_uat_ctl` so your existing shortcuts stay unchanged. Use that name in place of `k` in the troubleshooting notes too.

## Deployment steps

**Do steps 1–4 after the checks pass. Stop before step 5 until the maintenance window.** Keep the original Redis running throughout. Run one block at a time in the same Bash session. Stop on any error.

## 1. Open the folder and confirm UAT

If you are already in Redis-CMD, skip the cd line. Otherwise start in your UAT deployments directory.

~~~bash
cd Redis-CMD
pwd
ls ha.sh redis-ha.yaml scripts/ config/linux.env.example
echo "$KUBECONFIG"
~~~

Linux names are case-sensitive. If your folder is called `redis-cmd`, use that spelling. Use a trusted copy in a directory other users cannot modify. You do not need to edit the YAML or scripts.

Keep the namespace you entered above. Set the approved storage class only if it is not already set in this shell.

~~~bash
if [[ -z ${STORAGE:-} ]]; then read -r -p 'UAT storage class: ' STORAGE; fi
printf '%s\n' "$NS" "$STORAGE"
~~~

Use the active UAT kubeconfig. If the printed path is empty, relative or contains several paths, set CFG manually to one verified absolute UAT file instead.

~~~bash
CFG="${KUBECONFIG:-}"
# If needed, replace the line above with CFG=/absolute/path/to/uat-kubeconfig
CTX=$(command kubectl --kubeconfig "$CFG" config current-context)
redis_uat_ctl() { command kubectl --kubeconfig "$CFG" --context "$CTX" -n "$NS" "$@"; }
API=$(redis_uat_ctl config view --minify -o 'jsonpath={.clusters[0].cluster.server}')
NSUID=$(redis_uat_ctl get namespace "$NS" -o 'jsonpath={.metadata.uid}')
printf '%s\n' "$CTX" "$API" "$NS" "$NSUID"
redis_uat_ctl get pods -l app=redis-server -o wide
redis_uat_ctl get endpointslices -l kubernetes.io/service-name=redis-service -o wide
~~~

**Check:** confirm the cluster and namespace against your UAT records. Expect one running `redis-deployment-…` pod matching the old Service endpoint. Never use the Airflow or vector Redis pod.

## 2. Create UAT.env and check the setup

This block finds the running pod and image automatically. It does not overwrite an existing configuration.

~~~bash
SRC=redis-container
KEYDIR="$HOME/.config/fc-ha/uat-keys"
SOURCEPOD=$(redis_uat_ctl get pods -l app=redis-server --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
(
  set -euC
  umask 077
  [[ $SOURCEPOD == redis-deployment-* && $SOURCEPOD != *$'\n'* ]] || { echo 'STOP: expected one standalone pod'; exit 1; }
  IMAGE=$(redis_uat_ctl get pod "$SOURCEPOD" -o jsonpath='{.status.containerStatuses[?(@.name=="redis-container")].imageID}')
  [[ $IMAGE == *@sha256:* ]] || { echo 'STOP: missing full image digest'; exit 1; }
  mkdir -p "$KEYDIR"
  printf '%s\n' "CFG=$CFG" "CTX=$CTX" "API=$API" "NS=$NS" "NSUID=$NSUID" \
    "IMAGE=$IMAGE" "STORAGE=$STORAGE" "KEYDIR=$KEYDIR" "TLS=off" \
    > "$HOME/.config/fc-ha/UAT.env"
  bash ha.sh UAT check
)
~~~

**Check:** look for `Dry run passed`. If UAT.env already exists, review it privately against [the template](config/linux.env.example), then run `bash ha.sh UAT check`. Do not run install twice.

## 3. Prepare passwords and install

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

## 4. Prepare the application changes. Do not deploy them yet.

- Add [application-redis-ha.yml](app/application-redis-ha.yml) to Spring configuration. Append `redis-ha` to active profiles. Rebuild if the config is packaged.
- Merge [client-fragment.yaml](app/client-fragment.yaml) into each full application Deployment. Keep existing labels and environment variables. Replace the container name. Do not apply the fragment on its own.
- Include Login, Gateway, RBAC, jobs and listeners. Check custom Redis connection factories, Pub/Sub permissions and standalone URL overrides. Keep the same database, key prefixes, serializers and TTLs.
- Save the old deployment settings and replica counts. Confirm the source uses `/data/dump.rdb` and both containers have tar.

~~~bash
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- redis-cli CONFIG GET dir dbfilename
redis_uat_ctl exec "$SOURCEPOD" -c "$SRC" -- tar --help >/dev/null
redis_uat_ctl exec fc-ha-0 -c redis -- tar --help >/dev/null
~~~

**STOP HERE until maintenance.** If you reconnect to PuTTY, repeat step 1 and only the first three variable assignments in step 2. Recheck the original pod and Service. Do not repeat installation.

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
