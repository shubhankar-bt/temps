# Redis HA on Kubernetes • Windows CMD guide

Start here after extracting `Redis-CMD`. Run one command at a time in **Command Prompt**. Stop on an error. The existing Redis continues to serve login requests until you change the application configuration.

**Choose one path before installing.**

| Goal | Steps |
|---|---|
| First DEV test with fake sessions (recommended) | 1–6, then stop |
| Preserve existing sessions | Fresh installation with TLS on. Follow 1–4, skip 5–6 and follow 7–9 |

**Never run `demo` and `restore` on the same installation.** The demo starts empty. If you only have one DEV namespace and need the real data there, use a separate test cluster for the demo or arrange a clean deployment with your platform team. The names are fixed. Reinstalling over old volumes is blocked.

## 1. Open CMD and identify DEV

Change the example paths to yours. The folder must contain `ha.cmd` and `redis-ha.yaml`.

~~~bat
cd /d "E:\Workspace\Fincore Main\Redis-CMD"
dir
kubectl version --client
set "CFG=E:\Kubeconfigs\dev-kubeconfig"
kubectl --kubeconfig "%CFG%" config get-contexts
~~~

Choose the verified DEV context from the list. Replace `YOUR_DEV_CONTEXT` below.

~~~bat
set "CTX=YOUR_DEV_CONTEXT"
kubectl --kubeconfig "%CFG%" --context "%CTX%" config view --minify -o jsonpath="{.clusters[0].cluster.server}"
kubectl --kubeconfig "%CFG%" --context "%CTX%" get namespace backend -o jsonpath="{.metadata.uid}"
~~~

Confirm the server URL and namespace UID against your infrastructure team's DEV records. **Stop if the cluster looks like UAT or PROD or if the target is uncertain.**

~~~bat
notepad config\DEV.cmd
~~~

Fill in these values inside the existing quotes and save.

| Field | What to enter |
|---|---|
| CFG | Full path to your DEV kubeconfig |
| CTX | Verified context name |
| API | Exact server URL including port, if shown |
| NSUID | Verified UID of the backend namespace |
| KEYDIR | Private folder outside this project, for example `E:\Private\RedisDev` |
| TLS | `off` only for an approved isolated fake-data test. Use `on` for any restore or TLS rehearsal |

Keep this CMD window open. The following shortcut uses your saved target. Repeat it after reopening CMD. Direct kubectl commands bypass the launcher's checks, so verify the target first.

~~~bat
call config\DEV.cmd
set "K=kubectl --kubeconfig "%CFG%" --context "%CTX%" -n backend"
%K% get pods -o wide | findstr /i redis
%K% get storageclass
~~~

## 2. Fill in the public download's placeholders

Use the **existing Redis pod name** from step 1 in place of `YOUR_REDIS_POD`. The output should include an approved registry path and `@sha256:` digest. If it shows only an ID, get the full image reference from the registry team.

~~~bat
%K% get pod YOUR_REDIS_POD -o jsonpath="{.status.containerStatuses[0].imageID}"
notepad redis-ha.yaml
~~~

Use Ctrl+H to make these replacements in your private copy.

| File | Find | Replace with |
|---|---|---|
| `redis-ha.yaml` | `replace-me.invalid/redis-server:replace-me` twice | Same approved Redis image with digest in both places |
| `redis-ha.yaml` | `replace-me-storage-class` | Approved storage class for Redis |
| `ha.cmd` | `replace-me-storage-class` | Same storage class |

~~~bat
notepad ha.cmd
findstr /i /n "replace-me" redis-ha.yaml ha.cmd
~~~

**Expected** — no matching lines. If you downloaded an internal copy with values already filled in, verify them for DEV. Keep `scripts\*.sh` in Linux LF format. Do not run those files on Windows. Do not push private configuration, snapshots or passwords to GitHub.

## 3. Check the cluster and prepare credentials

~~~bat
ha.cmd DEV check
~~~

This validates the target and performs a server dry run. It creates no permanent resources. Confirm three eligible worker nodes, service account `redis-sa`, storage for three 5 GiB claims and no existing `fc-ha` resources. The package assumes namespace `backend` and DNS suffix `cluster.local`. Check the [infrastructure requirements](OPERATIONS.md) if anything differs.

In the restricted folder specified by KEYDIR, use your approved password manager to save two **different** random 32-byte secrets as lowercase hexadecimal text.

- `admin.txt` for administration and replication
- `app.txt` for the application

Each file must contain exactly 64 characters from `0–9` and `a–f` with no spaces, newline or byte order mark. Check file sizes without displaying passwords.

~~~bat
dir "%KEYDIR%"
~~~

Both files should show **64 bytes**. For TLS on, also supply `ca.crt`, `tls.crt` and `tls.key` in that folder. Confirm the certificate covers all three pod names in [the Spring configuration](app/application-redis-ha.yml), that the image supports TLS and that the application trusts the CA.

## 4. Install the new pods alongside the old Redis

~~~bat
ha.cmd DEV install
~~~

Type `DEV-install` when asked. Then run the following until the pods are Running.

~~~bat
ha.cmd DEV pods
~~~

Expect `fc-ha-0`, `fc-ha-1` and `fc-ha-2` on different nodes, each **0/2 Ready** for now. All three new claims should be Bound. Check that the existing `redis-service` still points only to the original Redis pod.

~~~bat
ha.cmd DEV verify
~~~

Expect three `verified` messages. **If keeping existing sessions, go directly to step 7.** Otherwise continue to step 5.

## 5. Test a new, empty Redis in DEV only

~~~bat
ha.cmd DEV demo
~~~

Type `DEV-demo`. The script initializes the empty database and starts all pods. Allow up to five minutes, then run these commands.

~~~bat
ha.cmd DEV pods
ha.cmd DEV status
~~~

Expect three **2/2 Ready** pods, a single primary (initially `fc-ha-0`), two connected replicas and healthy links. If discovery is still settling, wait a minute and retry `status`. Never rerun `demo` to fix a startup error.

## 6. Connect an isolated test client and prove failover

Use a test deployment with separate routing and test accounts. Keep shared Login, Gateway, jobs and real users on the original Redis.

1. Add [application-redis-ha.yml](app/application-redis-ha.yml) to the client's Spring configuration directory. If packaged in `src/main/resources`, rebuild the application image. Append `redis-ha` to active profiles, for example `dev,redis-ha`. Preserve the existing profiles.
2. Merge [client-fragment.yaml](app/client-fragment.yaml) into the client's full Deployment YAML. Replace the container placeholder with the actual name. Keep other environment variables and labels. Do **not** apply the fragment by itself.
3. Set `FC_HA_TLS` to `"false"` only if DEV uses `TLS=off`. Otherwise keep `"true"`. Confirm the pod label `fc-ha-client: "true"` and Secret `fc-ha-app` are present.
4. Remove conflicting standalone Redis host/URL overrides for that client. Check custom connection factories in shared libraries. They can bypass Spring Boot settings. Use Sentinel master `fincore`, all three Sentinel addresses on 26379 and primary-only session reads. Preserve the database index, serializers, keys and TTLs.
5. Deploy the complete test manifest using your normal process. Example with a reviewed file and deployment name you supply:

~~~bat
%K% apply -f "E:\Reviewed\test-client.yaml"
%K% rollout status deployment/YOUR_TEST_DEPLOYMENT
~~~

Sign in with a test account. Confirm the test session exists on the new system. Keep that browser session open.

~~~bat
ha.cmd DEV switch
~~~

Type `DEV-switch`. This deliberately changes the primary. It writes a temporary key, checks both replicas, promotes another Redis and checks the key and expiry.

~~~bat
ha.cmd DEV status
~~~

Look for `Verified promotion` from the switch and a different primary in status. Refresh using the same session, test a new login, logout and verify the old token is rejected. Test OTP reuse and Pub/Sub reconnection. A planned switch alone does not prove recovery from a worker failure.

**End of the first DEV test.** Do not connect shared services to this empty demo. Keep the old Redis online.

## 7. Restore existing sessions on a fresh TLS installation

Use an approved maintenance window. Complete steps 1–4 with `TLS=on` first. Prepare the application changes described in step 6 without deploying them yet. Rehearse recovery before using real data.

1. Record the original client configuration and replica counts. Pause ingress, drain requests and stop **all** Redis writers including background jobs. Keep the source Redis running. Ensure autoscaling cannot restart writers. Session expiry continues during the pause.
2. Confirm the original primary and its single Service endpoint. These examples assume the original container is named `redis`, the file is `/data/dump.rdb`, local CLI access is allowed and both containers include `tar`. Use approved authenticated access or backup tooling if those assumptions differ.

~~~bat
set "SOURCEPOD=YOUR_VERIFIED_OLD_POD"
%K% get endpointslices -l kubernetes.io/service-name=redis-service -o wide
%K% get pod %SOURCEPOD% -o wide
%K% exec %SOURCEPOD% -- redis-cli INFO replication
%K% exec %SOURCEPOD% -- redis-cli INFO keyspace
%K% exec %SOURCEPOD% -- redis-cli LASTSAVE
%K% exec %SOURCEPOD% -- redis-cli BGSAVE
~~~

3. Wait for the save to finish. Confirm a newer LASTSAVE, `rdb_bgsave_in_progress:0` and `rdb_last_bgsave_status:ok`. Stop if any check fails.

~~~bat
%K% exec %SOURCEPOD% -- redis-cli LASTSAVE
%K% exec %SOURCEPOD% -- redis-cli INFO persistence
~~~

4. Use an existing, empty, encrypted backup folder. Confirm `pushd` succeeds before copying. Stop on any error. Keep the snapshot outside the Git folder.

~~~bat
pushd "E:\RestrictedBackup"
%K% cp %SOURCEPOD%:/data/dump.rdb frozen.rdb -c redis
%K% cp frozen.rdb fc-ha-0:/data/dump.rdb -c redis --no-preserve
popd
ha.cmd DEV restore
~~~

5. Require `Seed ready` and compare key counts with the source, accounting for expired keys. Only then start the system.

~~~bat
ha.cmd DEV start
ha.cmd DEV status
~~~

Check both replicas have caught up, the dataset is present and a known test session has the expected remaining lifetime. Do not run `switch` on a restored system.

## 8. Switch application traffic and handle rollback

While traffic is paused, apply the client changes from step 6 to **every** Redis consumer, including Login, Gateway, RBAC, notifications, scheduled jobs and Pub/Sub. Keep TLS enabled. Confirm no client is still writing to the old Redis. Check actual application channel names against the default `fincore:*` Pub/Sub permissions.

Validate an existing session, new MFA login, logout, token replacement and permissions. Resume jobs and ingress only after successful checks. Keep the original system isolated until recovery is proven.

- **Before any writes on HA**, you can restore the original client configuration and resume against the verified original Redis.
- **After new writes on HA**, pause traffic again. Repair HA or recover the latest authoritative data. Switching to the old snapshot could restore revoked sessions.
- A temporary Redis failure should deny protected access with a temporary error such as HTTP 503. Preserve browser credentials. Return 401 only for confirmed invalid or expired authentication. Sentinel uses asynchronous replication, so a failover can interrupt login or lose recent updates.

## 9. Repeat in UAT and production

Use separate verified clusters, credentials, certificates and private configuration copies. Edit `config\UAT.cmd` or `config\PROD.cmd` and call that file in CMD to refresh CFG and CTX. Recreate the K shortcut from step 1. Replace DEV in **every** launcher command with the correct region. Confirm the API and UID again.

Follow `check → install → pods → verify → restore → start → status` with the freeze and backup steps above. Both regions block `demo` and `switch`. Before promotion, prove TLS, restore, actual worker failure, session recovery and peak-load behaviour. Review sizing, monitoring and [operational limits](OPERATIONS.md). The sample resource settings are for testing.

## If something fails

| Symptom | First check |
|---|---|
| STOP before installation | Check CFG, CTX, API, NSUID, storage class and password file sizes. |
| AlreadyExists or partial install | Inspect existing resources. Do not rerun install or delete claims blindly. |
| Pending | Check available workers, PVCs and storage quota. |
| ImagePullBackOff | Check both image references and registry access. |
| Still 0/2 after start | Inspect the logs below. Verify LF line endings, DNS, certificates and volume permissions. |
| Application cannot connect | Check profile, pod label, password Secret, TLS trust and custom Redis factory. |

~~~bat
%K% describe pod fc-ha-0
%K% logs fc-ha-0 -c redis --tail=50
%K% logs fc-ha-0 -c sentinel --tail=50
~~~

Use the affected pod name. Redact secrets and internal details before sharing output. Never send session dumps, credentials or private keys.

References: [Redis Sentinel](https://redis.io/docs/latest/operate/oss_and_stack/management/sentinel/), [kubectl cp](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_cp/), [Spring Boot Redis properties](https://docs.spring.io/spring-boot/3.3/appendix/application-properties/index.html).
