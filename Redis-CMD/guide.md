# Redis HA from a Linux jump server

Use **Bash** in the `Redis-CMD` folder. You need kubectl and the files from this folder. No Helm, PowerShell, root access or executable permission is needed. [Windows CMD instructions](guide-windows.md) are separate.

**First DEV test:** follow steps 1–6 with synthetic sessions. The new pods run alongside the existing Redis. Do not point shared applications at the empty demo. To preserve real sessions, use a **fresh TLS installation** and follow steps 1–4, then 7–8 instead.

## 1. Open the folder

~~~bash
cd /path/to/Redis-CMD
ls ha.sh redis-ha.yaml config/linux.env.example scripts/
bash --version
kubectl version --client
~~~

If you downloaded the earlier version, get the current folder from [GitHub](https://github.com/shubhankar-bt/temps/tree/main/Redis-CMD) through your approved transfer process. Use a separate copy if you already edited files. Keep the original public YAML and LF line endings. Do not run the scripts in `scripts/` directly. They run inside the Redis containers.

## 2. Find the correct DEV settings

Use the absolute path to your approved DEV kubeconfig. Your previous example contained UAT in its name. Verify the target with your platform team before proceeding.

~~~bash
CFG=/absolute/path/to/dev-kubeconfig
kubectl --kubeconfig "$CFG" config get-contexts
~~~

Replace the context below with the exact verified name. Keep this shell open for the rest of the steps.

~~~bash
CTX='your-dev-context'
k() { kubectl --kubeconfig "$CFG" --context "$CTX" -n backend "$@"; }
k config view --minify -o 'jsonpath={.clusters[0].cluster.server}{"\n"}'
k get namespace backend -o 'jsonpath={.metadata.uid}{"\n"}'
k get pods -o wide | grep -i redis
k get storageclass
~~~

Check the API URL and namespace UID against trusted DEV records. Choose your original Redis pod from the result. Use its actual name below.

~~~bash
SOURCEPOD='original-redis-pod-name'
k get pod "$SOURCEPOD" -o 'jsonpath={.status.containerStatuses[?(@.name=="redis")].imageID}{"\n"}'
~~~

The image should look like `registry/path/redis@sha256:...` with a full 64-character digest. If the output lacks the registry path, ask for the approved full reference. Never use a floating tag here.

## 3. Save the settings privately

~~~bash
umask 077
mkdir -p "$HOME/.config/fc-ha" "$HOME/.config/fc-ha/dev-keys"
cp -n config/linux.env.example "$HOME/.config/fc-ha/DEV.env"
echo "$HOME/.config/fc-ha/dev-keys"
vi "$HOME/.config/fc-ha/DEV.env"
~~~

In vi, press `i` to edit, then Esc and `:wq` followed by Enter to save. Fill in each line without quotes. Use actual absolute paths, not `$HOME` or `~` inside this file.

| Setting | Value |
|---|---|
| CFG | Full kubeconfig path |
| CTX | Verified DEV context |
| API | Exact server URL from step 2 |
| NSUID | Verified backend namespace UID |
| IMAGE | Full approved image with digest |
| STORAGE | Approved storage class name |
| KEYDIR | Full path printed by echo above |
| TLS | `off` only for an isolated synthetic DEV test on an approved network. Use `on` for real data. |

The launcher substitutes IMAGE and STORAGE in memory. **Do not edit redis-ha.yaml or ha.cmd.** All private files stay outside Git. If you reopen the shell, repeat step 2 before using the `k` shortcut. The launcher checks the API and UID on every run. Direct `k` commands use the current shell values.

~~~bash
bash ha.sh DEV check
~~~

This is a pre-install dry run. Nothing is installed. Check for three eligible workers, `redis-sa`, storage for three 5 GiB claims, namespace `backend` and DNS suffix `cluster.local`. Stop if there are existing fc-ha resources. If access to nodes or storage classes is denied, ask the platform administrator to run the preflight with approved access.

## 4. Install the separate pods

In KEYDIR prepare `admin.txt` and `app.txt` with different random 32-byte secrets. Each must contain exactly 64 lowercase hexadecimal characters without a newline. Use approved secret management. For an isolated DEV demo, if local generation is allowed, run this once. It refuses to overwrite existing files.

~~~bash
(
  set -euo pipefail
  set -C
  umask 077
  cd "$HOME/.config/fc-ha/dev-keys"
  for name in admin app; do
    openssl rand -hex 32 | tr -d '\n' > "$name.txt"
  done
  wc -c admin.txt app.txt
)
~~~

Expect 64 bytes each. Never paste the contents into chat or Git. For TLS on, also supply `ca.crt`, `tls.crt` and `tls.key` with the correct pod DNS names and configure client trust. See [TLS and access requirements](OPERATIONS.md).

~~~bash
bash ha.sh DEV install
~~~

Type `DEV-install` when prompted. Run the next command until three new pods are Running on separate nodes and their claims are Bound.

~~~bash
bash ha.sh DEV pods
~~~

**0/2 Ready is expected at this point.** Confirm the old redis-service still targets only the old Redis pod. Then run:

~~~bash
bash ha.sh DEV verify
~~~

Expect three verified messages. Stop on any error. Do not rerun a partially completed install or remove claims. **For existing data go to step 7 now.**

## 5. Start the empty DEV demo

~~~bash
bash ha.sh DEV demo
~~~

Type `DEV-demo`. Allow up to five minutes. Then run the following.

~~~bash
bash ha.sh DEV pods
bash ha.sh DEV status
~~~

Expect three **2/2 Ready** pods, one primary (initially fc-ha-0), two connected replicas and healthy links. Allow a minute for Sentinel discovery and retry status if needed. Never run demo twice.

## 6. Connect one test client and test failover

1. Use an isolated Spring Boot test deployment and fake accounts. Keep normal login traffic on the existing Redis.
2. Add [application-redis-ha.yml](app/application-redis-ha.yml) to Spring configuration and append `redis-ha` to active profiles. Rebuild if packaged inside the application.
3. Merge [client-fragment.yaml](app/client-fragment.yaml) into the complete application Deployment. Replace the container name. Keep label `fc-ha-client: "true"` and Secret `fc-ha-app`. Set `FC_HA_TLS` to `"false"` only for the plaintext demo. Never apply the fragment alone.
4. Remove conflicting standalone Redis URL overrides. Check custom Lettuce factories use Sentinel master `fincore`, all three Sentinel endpoints, both sets of credentials and primary-only reads. Retain serializers, database, key prefixes and TTLs. Deploy the reviewed test application through your usual process.
5. Log in to the test application and keep the session open. Run a controlled promotion.

~~~bash
bash ha.sh DEV switch
bash ha.sh DEV status
~~~

Confirm `DEV-switch`. Look for `Verified promotion` and a new primary. The launcher checks that a temporary key and its expiry survived. Verify the open session, fresh login, logout, OTP replay protection and notification reconnection. A planned switch alone does not prove recovery from an unexpected outage.

**Stop here for the first demo.** The demo and restore paths require separate fresh volumes. If you need the same namespace later, coordinate retention and removal of only the isolated demo resources with the platform team.

## 7. Restore existing sessions during a maintenance window

Use a fresh installation after step 4 with TLS on. Prepare every consumer as in step 6 without switching traffic yet. Confirm the current shell's `k` function targets the correct region. Record the original client configuration and the rollback owner.

1. Drain requests and pause all writers, jobs and autoscaling. Keep the original Redis running. Verify its pod matches the old service endpoint. The commands below assume approved local CLI access, a container named redis, `/data/dump.rdb` and tar in both containers. Use your approved backup tool if different. Check memory and disk headroom first.

~~~bash
k get endpointslices -l kubernetes.io/service-name=redis-service -o wide
k get pod "$SOURCEPOD" -o wide
k exec "$SOURCEPOD" -- redis-cli INFO replication
k exec "$SOURCEPOD" -- redis-cli INFO keyspace
k exec "$SOURCEPOD" -- redis-cli LASTSAVE
k exec "$SOURCEPOD" -- redis-cli BGSAVE
~~~

2. Wait for completion. Require a newer LASTSAVE, `rdb_bgsave_in_progress:0` and `rdb_last_bgsave_status:ok`.

~~~bash
k exec "$SOURCEPOD" -- redis-cli LASTSAVE
k exec "$SOURCEPOD" -- redis-cli INFO persistence
~~~

3. Use an approved encrypted backup location. Replace the example path. Run each command separately and stop on errors.

~~~bash
umask 077
BACKUP=$(mktemp -d /approved/encrypted/path/redis.XXXXXXXX)
test -n "$BACKUP" && k cp "$SOURCEPOD:/data/dump.rdb" "$BACKUP/frozen.rdb" -c redis
test -n "$BACKUP" && test -s "$BACKUP/frozen.rdb" && k cp "$BACKUP/frozen.rdb" fc-ha-0:/data/dump.rdb -c redis --no-preserve
bash ha.sh DEV restore
~~~

4. Require `Seed ready` and reconcile source and restored counts allowing for expired keys. Then run:

~~~bash
bash ha.sh DEV start
bash ha.sh DEV status
~~~

Check both replicas caught up and a known session has the expected remaining TTL. Keep backups protected according to your retention policy.

## 8. Cut over and repeat in higher environments

Keep traffic paused. Migrate all Redis clients together, including Gateway, Login, RBAC, jobs and Pub/Sub. Confirm the channel permissions match your application. Verify no writers remain on the old system. Test existing and fresh sessions, MFA, logout and permissions before reopening traffic.

- Before any new authoritative writes, you can return all clients to the verified original dataset.
- Once HA has accepted writes, freeze again and recover from current authoritative data. Pointing clients to a stale snapshot can revive revoked sessions.
- A Redis outage should temporarily deny protected access without deleting browser credentials. Replication is asynchronous. Failover can interrupt login or lose recent writes.

For UAT and PROD, create separate `UAT.env` and `PROD.env` from the template. Use verified targets, unique KEYDIRs and `TLS=on`. Repeat steps 1–4 and 7–8, replacing DEV in commands and filenames with the region. Demo and switch are blocked there. Check the [production checklist](OPERATIONS.md) and test restore, TLS, actual worker loss and peak load before promotion. The older command examples in OPERATIONS.md are for Windows. Use this guide for Bash.

## Troubleshooting

- **Wrong API or UID** — stop and recheck the target.
- **Pending** — check storage, worker placement and quota.
- **ImagePullBackOff** — verify registry access and digest.
- **0/2 after startup** — inspect logs, DNS, file permissions and certificates.
- **Application connection error** — check profile, label, Secret, TLS trust and any manual client factory.

~~~bash
k describe pod fc-ha-0
k logs fc-ha-0 -c redis --tail=50
k logs fc-ha-0 -c sentinel --tail=50
~~~

Replace the pod name as needed. Redact sensitive information before sharing logs.
