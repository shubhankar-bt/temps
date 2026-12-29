# Redis HA • UAT from PuTTY

Work in Bash on the Linux jump server. Use this entire folder from the same commit. No Helm, Windows commands or Redis certificates are needed. The Kubernetes API continues using your existing kubeconfig.

**Plan:** stage three new pods first. The original Redis stays online. Pause writers only for the final snapshot and cutover. Never start shared UAT or PROD with an empty demo. Stop on the first error.

## 1. Verify UAT and find the original Redis

Use a private directory on the jump server. Do not run privileged scripts from a shared writable directory. Replace the example folder path. Run the blocks in the same Bash shell.

~~~bash
cd /path/to/Redis-CMD
ls ha.sh redis-ha.yaml scripts/ config/linux.env.example
kubectl version --client
printf '%s\n' "${KUBECONFIG:-$HOME/.kube/config}"
~~~

Set CFG to the verified **single absolute path**. If the printed value is a colon-separated list or an alias selects another cluster, choose the correct UAT file explicitly. Replace the namespace placeholder with the namespace of your standalone Redis.

~~~bash
CFG="${KUBECONFIG:-$HOME/.kube/config}"
CTX=$(kubectl --kubeconfig "$CFG" config current-context)
NS='YOUR_UAT_NAMESPACE'
k() { kubectl --kubeconfig "$CFG" --context "$CTX" -n "$NS" "$@"; }
API=$(k config view --minify -o 'jsonpath={.clusters[0].cluster.server}')
NSUID=$(k get namespace "$NS" -o 'jsonpath={.metadata.uid}')
printf '%s\n' "$CFG" "$CTX" "$API" "$NS" "$NSUID"
k get pods -l app=redis-server -o wide
k get endpointslices -l kubernetes.io/service-name=redis-service -o wide
k get storageclass
~~~

Verify the target with your infrastructure records. The existing Service endpoint must match the **one** standalone pod. Do not use Airflow or vector Redis. Replace the two placeholders below with the current pod name and approved RWO storage class. Confirm the source container name. This guide assumes redis-container.

~~~bash
SOURCEPOD='YOUR_CURRENT_STANDALONE_POD'
STORAGE='YOUR_STORAGE_CLASS'
SRC=redis-container
IMAGE=$(k get pod "$SOURCEPOD" -o jsonpath='{.status.containerStatuses[?(@.name=="redis-container")].imageID}')
printf '%s\n' "$IMAGE"
k exec "$SOURCEPOD" -c "$SRC" -- redis-cli INFO replication
k exec "$SOURCEPOD" -c "$SRC" -- redis-cli CONFIG GET dir dbfilename
~~~

Confirm the source is the intended primary, uses /data/dump.rdb and the image is approved and pinned by a full registry path ending in @sha256 plus its digest. If CLI authentication is required, use your existing secure access procedure. Do not disable authentication.

## 2. Save the private configuration and run the dry run

The launcher reads NS from your local file. The pods get their namespace directly from Kubernetes. Leave the public YAML placeholders unchanged.

~~~bash
umask 077
KEYDIR="$HOME/.config/fc-ha/uat-keys"
mkdir -p "$KEYDIR"
(
  set -euC
  printf '%s\n' "CFG=$CFG" "CTX=$CTX" "API=$API" "NS=$NS" "NSUID=$NSUID" \
    "IMAGE=$IMAGE" "STORAGE=$STORAGE" "KEYDIR=$KEYDIR" "TLS=off" \
    > "$HOME/.config/fc-ha/UAT.env"
)
bash ha.sh UAT check
~~~

If the private file already exists, the block refuses to overwrite it. Review it with `vi "$HOME/.config/fc-ha/UAT.env"` and compare it with [the template](config/linux.env.example). Keep paths absolute and values unquoted. Do not source the file. Repeat step 1 if the shell changes.

**Expected** — Dry run passed. Confirm three eligible workers, three 5 GiB claims, image pull access through the namespace default service account, cluster.local DNS and sufficient quota. This check does not create permanent resources.

## 3. Prepare the two passwords

No CA, certificate, private key or Java Redis truststore is needed. Redis and Sentinel passwords and data travel without transport encryption. Use this only on a trusted network with effective isolation. Check the [network requirements](OPERATIONS.md) before sending login data.

Use your approved secret manager. Save two different 32-byte random values as exactly 64 lowercase hex characters each, without a newline, in admin.txt and app.txt in KEYDIR. If local generation is allowed, this example refuses to overwrite files.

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

Expect 64 bytes each. Store recovery copies securely. Never post the passwords or private settings.

## 4. Stage the new pods

~~~bash
bash ha.sh UAT install
~~~

Type **UAT-install**. Check progress until the pods are Running on separate nodes and all three new PVCs are Bound.

~~~bash
bash ha.sh UAT pods
bash ha.sh UAT verify
~~~

**0/2 Ready is normal now.** Both containers wait for a seed. Expect three verified messages. Compare the old Service endpoints with step 1. If anything fails, inspect [troubleshooting](OPERATIONS.md) before retrying. Do not delete claims.

## 5. Prepare the application change before pausing traffic

- Add [application-redis-ha.yml](app/application-redis-ha.yml) to Spring configuration. Append redis-ha to active profiles and rebuild if packaged. Keep existing database number, serializers, keys and TTLs.
- Merge [client-fragment.yaml](app/client-fragment.yaml) into each complete Deployment template. Replace the container placeholder. Preserve the other labels and environment variables. The label fc-ha-client=true grants network access. FC_HA_NAMESPACE comes from the pod and FC_HA_PASSWORD comes from fc-ha-app. Clients must be in the same namespace.
- Set aside old standalone host/URL overrides. Inspect custom Redis factories, reactive clients and Pub/Sub listeners. Verify all use the fincore Sentinel master, both usernames and passwords, primary reads and the three pod DNS names. Check the actual application Pub/Sub channels against the ACL. Confirm the application has no environment override forcing SSL.
- Prepare all client deployments for one coordinated rollout. Include Login, Gateway, shared utilities, RBAC, jobs and listeners. Save original manifests and replica counts. Do not route them yet.

## 6. Maintenance window only • copy the final session snapshot

Pause new requests, drain running work, stop all writers and prevent jobs or autoscaling from restarting them. Keep the original Redis running. Reconfirm the original endpoint and pod name. Check disk and memory headroom. Use both commands below to verify tar is present before copying.

~~~bash
k exec "$SOURCEPOD" -c "$SRC" -- tar --help >/dev/null
k exec fc-ha-0 -c redis -- tar --help >/dev/null
k exec "$SOURCEPOD" -c "$SRC" -- redis-cli INFO keyspace
k exec "$SOURCEPOD" -c "$SRC" -- redis-cli LASTSAVE
k exec "$SOURCEPOD" -c "$SRC" -- redis-cli BGSAVE
~~~

Wait for completion. Check LASTSAVE increased and the output shows rdb_bgsave_in_progress:0 and rdb_last_bgsave_status:ok. Stop if writers are still active.

~~~bash
k exec "$SOURCEPOD" -c "$SRC" -- redis-cli LASTSAVE
k exec "$SOURCEPOD" -c "$SRC" -- redis-cli INFO persistence
~~~

Replace the path with a restricted encrypted backup directory. Use your approved backup transfer instead if tar is unavailable. The original container is redis-container. The new container is redis.

~~~bash
BACKUP=$(mktemp -d /approved/encrypted/path/redis.XXXXXXXX)
test -n "$BACKUP" && k cp "$SOURCEPOD:/data/dump.rdb" "$BACKUP/frozen.rdb" -c "$SRC"
test -n "$BACKUP" && test -s "$BACKUP/frozen.rdb" && k cp "$BACKUP/frozen.rdb" fc-ha-0:/data/dump.rdb -c redis --no-preserve
~~~

After both copies succeed, run:

~~~bash
bash ha.sh UAT restore
~~~

Confirm **UAT-restore**. Require **Seed ready**. Compare key counts and expiries with the source, allowing for elapsed time. The script validates the snapshot and prepares AOF before starting any network-facing primary.

## 7. Start, validate and switch traffic

~~~bash
bash ha.sh UAT start
bash ha.sh UAT pods
bash ha.sh UAT status
~~~

Confirm **UAT-start**. Expect three 2/2 pods. Sentinel discovery may take another minute. Retry status only. Require one initial primary fc-ha-0, two online replicas, matching primary discovery, all three Sentinels seeing both replicas, and healthy AOF. Check offsets converge and a test session has the expected remaining lifetime.

Keep ingress closed. Deploy the reviewed client changes together and verify no writes reach the old source. Test existing login, new MFA, logout, invalidated token, permissions and notifications. Reopen traffic only after passing. See [rollback](OPERATIONS.md) before the first application write.

## 8. Other environments

Use a fresh private file and credentials per region. For PROD use PROD.env, PROD commands and verified production settings. Repeat the restore procedure. Do not reuse UAT data. For an isolated DEV demo only, substitute DEV for UAT through step 4, then run `bash ha.sh DEV demo`, `bash ha.sh DEV status` and `bash ha.sh DEV switch`. Empty demo and forced switch are blocked in UAT and PROD. Test real disruption only in an approved isolated environment.
