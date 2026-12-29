# Redis HA in UAT • Linux / PuTTY

**Start here.** Paste one block at a time in the same Bash window. Stop on any error. Blocks A–F leave the existing Redis running and make no persistent cluster changes. Keep the output private.

## Current UAT progress — resume here

**Checkpoint reviewed on 29 December 2026**

- [x] A–D. UAT identity, source pod, image and original Service checked.
- [x] E. Private settings file created with permissions 600.
- [x] F. Server-side dry run passed.
- [x] Step 3. Both password files created, Kubernetes resources installed, three new pods Running on three separate workers, zero restarts, all three 5Gi PVCs Bound, and all three staging verification checks passed.
- [x] Step 4a. Source RDB location and both tar checks completed (operator confirmed).
- [x] Step 4b-3 and 4b-4. Sixteen deployment patches prepared and all sixteen server-side dry runs passed.
- [ ] Step 4b-1/2 verification and 4b-5. Confirm shared ConfigMap and application Secret exist with the expected keys, check all Redis consumers and confirm Login's connection factory.
- [x] Step 4c. Startup script updated, script ConfigMap applied, all three staged pods recreated, and existing Redis endpoint unchanged.
- [x] Step 4c final verification. All three staged pods Running on separate workers with zero restarts, all PVCs Bound and all three verification messages passed.
- [x] Step 5 snapshot test. BGSAVE succeeded; LASTSAVE increased and RDB status was OK (93 keys in db0 before save, 55 with TTL).
- [ ] Step 5 final migration snapshot. Confirm all writers are paused and take a fresh snapshot immediately before copying.
- [ ] Step 6. Backup copy failed because the illustrative directory does not exist. Restore and start have not run.
- [ ] Step 7. Application migration pending.

**Current checkpoint: snapshot test passed; backup path error in Step 6.** Complete the remaining Step 4b-5 application checks first, and ensure maintenance is active before taking the final snapshot in Step 5. Then resume Step 6 using an actual approved backup directory. The previous copy did not run because mktemp failed. Do not repeat the script update, pod deletion, or patch generation. Retain the existing private patch directory. Sixteen deployment patch dry runs passed; a dry run alone does not verify referenced ConfigMap/Secret keys or Redis connectivity. Do not repeat password generation, the dry run or installation. The existing Redis pod remains 1/1 Ready in the supplied output, and its Service endpoint is unchanged. The new pods show 0/2 Ready by design while waiting for restore and start. The staging verification confirms required binaries and writable directories; replication, Sentinel quorum and application connectivity have still to be tested after startup.

If using a new PuTTY session, repeat only A–D to restore the shell variables. Then go directly to step 4b-5.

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

### 4b. Prepare application connection changes (copy-paste commands)

The Step 4c final verification and patch preparation are complete in UAT. The earlier commands below are retained for reference. Resume at 4b-5. These commands create only a separate ConfigMap and prepare local patches. They do not restart any applications. Keep the existing config-redis unchanged.

**4b-1. Create the shared ConfigMap once**

~~~bash
redis_uat_ctl create configmap config-redis-ha \
  --from-literal=SPRING_DATA_REDIS_SENTINEL_MASTER=fincore \
  --from-literal=SPRING_DATA_REDIS_SENTINEL_NODES="fc-ha-0.fc-ha.${NS}.svc.cluster.local:26379,fc-ha-1.fc-ha.${NS}.svc.cluster.local:26379,fc-ha-2.fc-ha.${NS}.svc.cluster.local:26379" \
  --from-literal=SPRING_DATA_REDIS_USERNAME=fincore \
  --from-literal=SPRING_DATA_REDIS_SENTINEL_USERNAME=fincore \
  --from-literal=SPRING_DATA_REDIS_SSL_ENABLED=false
~~~

If it already exists, inspect rather than overwrite. Verify the five entries, the pre-existing application Secret and the old ConfigMap key names without showing password contents. Check for SPRING_DATA_REDIS_URL or SPRING_DATA_REDIS_CLUSTER_NODES; resolve any conflicting values before deploying.

~~~bash
redis_uat_ctl get configmap config-redis-ha -o yaml
redis_uat_ctl get secret fc-ha-app -o name
redis_uat_ctl get configmap config-redis -o go-template='{{range $key, $value := .data}}{{printf "%s\n" $key}}{{end}}'
~~~

**4b-2. Discover deployments using the existing ConfigMap**

~~~bash
redis_uat_ctl get deployments -o go-template='{{range .items}}{{$d := .metadata.name}}{{range .spec.template.spec.containers}}{{$c := .name}}{{range .envFrom}}{{if .configMapRef}}{{if eq .configMapRef.name "config-redis"}}{{printf "%s %s\n" $d $c}}{{end}}{{end}}{{end}}{{end}}{{end}}'
~~~

The two columns are deployment name and container name. Expect Login, Common Master and other consuming applications. Review the complete list; any Redis consumers that connect using other configuration (including jobs, StatefulSets or gateway outside this namespace) must also be identified. Do not change Airflow Redis or Redis Vector.

**4b-3. Prepare the patches without deployment changes**

This block uses Python 3 (standard library only) to prepare one patch per deployment discovered directly from config-redis. It saves the original deployment locally and creates the patch for the matching containers only. The local directory is private; never upload the originals. It does not read secret contents. If Python 3 is unavailable, use the manual deployment changes in [client-fragment.yaml](app/client-fragment.yaml) and the Sentinel profile alternative or ask for the manual patch.

~~~bash
command -v python3
~~~

~~~bash
PATCHDIR=$(mktemp -d "$HOME/.config/fc-ha/client-patches.XXXXXX")
export PATCHDIR
echo "$PATCHDIR"
~~~

~~~bash
(
  set -euo pipefail
  umask 077
  redis_uat_ctl get deployments -o json | python3 -c '
import json, os, sys
from pathlib import Path
directory = Path(os.environ["PATCHDIR"])
keys = ["SPRING_DATA_REDIS_SENTINEL_MASTER", "SPRING_DATA_REDIS_SENTINEL_NODES", "SPRING_DATA_REDIS_USERNAME", "SPRING_DATA_REDIS_SENTINEL_USERNAME", "SPRING_DATA_REDIS_SSL_ENABLED"]
passwords = ["SPRING_DATA_REDIS_PASSWORD", "SPRING_DATA_REDIS_SENTINEL_PASSWORD"]
count = 0
for dep in json.load(sys.stdin)["items"]:
    name = dep["metadata"]["name"]
    containers = []
    for c in dep["spec"]["template"]["spec"]["containers"]:
        if not any(x.get("configMapRef", {}).get("name") == "config-redis" for x in c.get("envFrom", [])):
            continue
        if name.startswith(("airflow", "redis-")):
            continue
        existing = {e["name"] for e in c.get("env", [])}
        conflicts = existing.intersection(keys + passwords + ["SPRING_DATA_REDIS_URL", "SPRING_DATA_REDIS_CLUSTER_NODES"])
        if conflicts:
            sys.exit("STOP: {}/{} has conflicting Redis settings: {}".format(name, c["name"], sorted(conflicts)))
        env = [{"name": k, "valueFrom": {"configMapKeyRef": {"name": "config-redis-ha", "key": k}}} for k in keys]
        env += [{"name": k, "valueFrom": {"secretKeyRef": {"name": "fc-ha-app", "key": "password"}}} for k in passwords]
        containers.append({"name": c["name"], "env": env})
    if containers:
        patch = {"spec": {"template": {"metadata": {"labels": {"fc-ha-client": "true"}}, "spec": {"containers": containers}}}}
        (directory / (name + ".original.json")).write_text(json.dumps(dep, indent=2))
        (directory / (name + ".patch.json")).write_text(json.dumps(patch, indent=2))
        print(name, " ".join(c["name"] for c in containers))
        count += 1
if not count:
    sys.exit("STOP: no eligible deployments found")
print(f"Prepared {count} deployment patches")
'
)
~~~

The patch uses explicit environment references to the shared ConfigMap and Secret. It leaves the existing envFrom list, active profile, labels, images and other settings unchanged. This achieves the same configuration as adding config-redis-ha to envFrom, so do not do both.

**4b-4. Validate the prepared patches**

~~~bash
(
  set -euo pipefail
  for patch in "$PATCHDIR"/*.patch.json; do
    name=$(basename "$patch" .patch.json)
    redis_uat_ctl patch deployment "$name" --type=strategic --patch-file "$patch" --dry-run=server -o name
  done
)
~~~

All patches should pass the server-side dry run. No live deployment change occurs. Preserve the directory path for the maintenance window. If an error occurs, stop and inspect it. Do not run the patch without --dry-run=server yet.

**4b-5. START HERE — final application checks before cutover**

First confirm the five shared ConfigMap settings and the expected application Secret key. Do not display the Secret contents.

~~~bash
redis_uat_ctl get configmap config-redis-ha -o yaml
redis_uat_ctl get secret fc-ha-app -o go-template='{{range $key, $value := .data}}{{printf "%s\n" $key}}{{end}}'
~~~

Expect the three Sentinel addresses on port 26379, master and usernames fincore, SSL false, and the Secret key password. Check the existing patch directory (do not regenerate it):

~~~bash
printf '%s\n' "$PATCHDIR"
ls "$PATCHDIR"/*.patch.json | wc -l
~~~

Expect 16. If the shell was reopened, set PATCHDIR to the original private directory path from patch generation first. Confirm there are no Redis consumers missing from the list (Gateway, external clients, StatefulSets, scheduled jobs, etc.). The process-status workload had a pre-existing CrashLoopBackOff; investigate or agree its treatment before migration.



The Login application.yml has an additional custom root redis section. Search the Login source for RedisStandaloneConfiguration, LettuceConnectionFactory, JedisConnectionFactory and custom redis property bindings. If it constructs its own standalone factory, update that factory to support Sentinel first. The common-utilities RedisConfig injects Spring-managed RedisConnectionFactory in the reviewed code and may stay unchanged. Confirm the deployed versions. Check all Redis consumers, custom Redis URL/cluster settings, ConfigMap overrides, Pub/Sub channels and any non-Spring clients. A successful Kubernetes dry run does not test application connectivity.

Do not apply any application patches until Step 7. Preserve existing database, TTLs, key formats and serialization. Retain the old config-redis and the original deployment settings for rollback.

### 4c. Update the notification channel permissions before restore

**Completed in UAT.** The startup script and ConfigMap corrections are already applied. All three recreated pods are Running with zero restarts and passed staging verification. The commands below are kept as troubleshooting reference. The original Service endpoint and all three PVCs remained unchanged. The apply annotation warning is expected for the first apply of a previously imperatively created ConfigMap.

To recheck if needed:

~~~bash
bash ha.sh UAT pods
~~~

When all three are Running, run:

~~~bash
bash ha.sh UAT verify
~~~

If fc-ha-2 is still Pending, inspect the scheduling/storage events:

~~~bash
redis_uat_ctl describe pod fc-ha-2
~~~

Do not delete pods again, delete PVCs, or run status/start/restore while any staging verification is incomplete. The status command is intended for after data restore and startup. Once all three verification messages succeed, finish Step 4b and proceed only during maintenance.

**Earlier instructions for reference (already completed in UAT):**

The reviewed notification and report/journal code uses `notifications:push` and `notifications:progress`. The initial Redis ACL permits only `fincore:*` channels. The updated startup script also permits these two exact channels. Confirm any UAT overrides to the progress topic or other Pub/Sub channels before migration.

The three HA pods are still staged and have no restored data. Run the following only before restore/start. Check that all three verification messages succeed first.

~~~bash
bash ha.sh UAT verify
~~~

In the trusted local Redis-CMD directory, replace only the old ACL channel pattern in scripts/start.sh (if you already downloaded the updated file, this is a no-op).

~~~bash
sed -i 's/resetchannels \&fincore:\* -@all/resetchannels \&fincore:* \&notifications:push \&notifications:progress -@all/' scripts/start.sh
sh -n scripts/start.sh
grep -F 'resetchannels &fincore:* &notifications:push &notifications:progress -@all' scripts/start.sh
~~~

Only if the grep finds the corrected ACL, update the staged script ConfigMap. This touches only the new HA resources.

~~~bash
(
  set -euo pipefail
  bash ha.sh UAT verify
  redis_uat_ctl create configmap fc-ha --from-file=scripts/{common,start,probe,seed,manage}.sh --dry-run=client -o yaml | redis_uat_ctl apply -f -
  redis_uat_ctl get configmap fc-ha -o jsonpath='{.data.start\.sh}' | grep -F 'resetchannels &fincore:* &notifications:push &notifications:progress -@all'
)
~~~

Recreate only the three staged HA pods so all startup processes read the updated script. Do not restart or delete the original Redis pod or any PVC.

~~~bash
redis_uat_ctl delete pod fc-ha-0 fc-ha-1 fc-ha-2
~~~

Wait until the three pods are Running again, then run:

~~~bash
bash ha.sh UAT pods
bash ha.sh UAT verify
~~~

Expect three Running pods at 0/2 Ready, three Bound PVCs, three verified messages and the original Redis Service endpoint unchanged. Stop on any error. After startup, test real notification/progress delivery and all other Redis operations with the app account before reopening traffic.

**STOP HERE until maintenance.** If you reconnect to PuTTY, repeat only blocks A–D in step 1. Recheck the original pod and Service. Do not repeat installation.

## 5. During maintenance, take a final snapshot

The earlier BGSAVE succeeded. It may have been taken while applications were still writing. Before the final migration snapshot, block new requests, drain active work and pause every Redis writer, including jobs and autoscaling that could restart writers. Keep the old Redis up. Confirm the existing application configuration checks are complete. If there was any interruption or uncertainty, rerun the final snapshot after all writers are paused. Verify the source is the intended primary and has enough disk and memory for a snapshot.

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

**Do not paste a placeholder backup path.** Enter a real, existing, approved restricted backup directory on the jump server when prompted. The RDB contains session data; use approved encrypted storage. Keep the backup outside Redis-CMD and GitHub. If no approved directory is available, obtain one before copying. If the previous copy failed, keep the original Redis running and reconfirm all writers are paused before taking a fresh snapshot in step 5.

~~~bash
read -r -p 'Enter the approved existing backup directory: ' BACKUP_BASE
~~~

Confirm the directory is valid before continuing:

~~~bash
if [[ $BACKUP_BASE == /* && -d $BACKUP_BASE && -w $BACKUP_BASE ]]; then echo 'Backup directory OK'; else echo 'STOP: choose an existing writable absolute directory'; fi
~~~

~~~bash
(
  set -eu
  umask 077
  [[ $BACKUP_BASE == /* && -d $BACKUP_BASE && -w $BACKUP_BASE ]] || { echo 'STOP: invalid backup directory'; exit 1; }
  BACKUP=$(mktemp -d -- "$BACKUP_BASE/redis.XXXXXXXX")
  echo "Backup directory: $BACKUP"
  redis_uat_ctl cp "$SOURCEPOD:/data/dump.rdb" "$BACKUP/frozen.rdb" -c "$SRC"
  test -s "$BACKUP/frozen.rdb"
  redis_uat_ctl cp "$BACKUP/frozen.rdb" fc-ha-0:/data/dump.rdb -c redis --no-preserve
  echo 'Backup copied to staged primary'
)
~~~

Only after the copy succeeds, run:

~~~bash
bash ha.sh UAT restore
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

Keep traffic paused. Recheck the patch directory, the approved consumer list, saved replica counts and all application prerequisites from step 4. Only after step 6 passes, apply the reviewed deployment patches during cutover. For each approved deployment, use the same patch command from 4b-4 without --dry-run=server. Restore the intended replica counts and confirm successful rollouts. Include separately prepared consumers that were not discovered by config-redis. Confirm no clients still write to the old Redis. Test an existing session, new login, OTP, logout, old-token rejection, permissions and notifications. Resume jobs and traffic only after checks pass.

**Rollback:** before any writes to the new Redis, you can restore the old client settings. After any new writes, keep traffic paused and reconcile the latest data first. Switching straight back can restore revoked sessions. Keep the original deployment and backup until recovery is verified.

[Operations and troubleshooting](OPERATIONS.md) · [Windows guide](guide-windows.md)
