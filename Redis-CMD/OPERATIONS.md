# Operating the FinCore Redis HA deployment

## Design and assumptions

The same redis-ha.yaml runs in each region with separate verified config files. The CMD launcher creates a ConfigMap from scripts, settings, Secrets, a headless Service, PodDisruptionBudget, ingress NetworkPolicy and a three-pod StatefulSet. Each worker hosts a Redis server and Sentinel sharing one persistent claim. Redis has 768Mi limit and Sentinel 128Mi. The headless Service publishes unready addresses for initial discovery. Never connect the application directly to fc-ha:6379. Its DNS includes replicas.

Bootstrap uses fc-ha-0 only for the first seed. Each Sentinel saves its own configuration on its claim. Redis startup requires two agreeing discovery responses and refuses an elected primary with no AOF manifest. This is a startup safeguard, not write fencing. Loss of claims, two-node failures, stale volume restoration and a whole-cluster restart require operator assessment. An empty replacement claim waits for initialization by design. Never release a replacement as primary without a verified recovery plan.

Quorum is two, down detection 15 seconds and failover timeout 60 seconds. These are tuning parameters, not recovery guarantees. The 5-second replica-lag limit and one required replica can reject writes during resync or partition. This is intentional for sessions. The check does not guarantee that a particular write replicated. AOF everysec can lose recent changes. Redis maxmemory 384mb, noeviction and 16mb replication backlog are trial values. Alert on OOM/write rejection. Snapshot peaks in the supplied environment are insufficient for sizing production.

## Credentials and networking

Pin an approved Redis digest in both container definitions before deployment. Validate vendor patches, image scan, Redis TLS build, Redis CLI TLS, /bin/sh, timeout, redis-check-rdb and the other utilities tested by verify. Scan and approve a patched digest before promotion. Make any digest change to both containers and retest. Use node/zone placement appropriate to actual failure domains. Required host anti-affinity does not prove zone isolation.

Keep the service account token disabled. Restrict Secret, exec, logs, backups and PVC access, enable encryption at rest and test recovery. Secret contents are not encrypted by base64. The ACL files and persistent configuration contain credentials. Use unique secrets per region. The default identity is privileged for internal operation. The fincore user has limited Sentinel discovery and broad application data permissions, including scripting and all keys. Pub/Sub channels are limited to fincore:* by default. Inventory real channels including Spring Session events, key prefixes and commands before migration. Restrict ACLs by service and approve only needed channels. Never grant app access to __sentinel__:hello. Check ACL LOG internally for denied commands. Do not give applications fc-ha-auth.

Ingress permits pods in backend with fc-ha-client=true and members of this StatefulSet. Check additive policies, label permissions and CNI enforcement. Provide DNS, peer and application egress where default-deny applies. No external Service is required.

For TLS=on provide ca.crt, tls.crt (chain) and tls.key (PEM, noninteractive) in KEYDIR. The certificate must cover fc-ha-0.fc-ha.backend.svc.cluster.local, fc-ha-1.fc-ha.backend.svc.cluster.local and fc-ha-2.fc-ha.backend.svc.cluster.local. Use server and client EKUs appropriate to internal replication and Sentinel. This version shares one certificate across members and uses server TLS with ACL passwords, not mandatory client certificates. Verify this matches your security policy. If individual identities or mandatory mTLS are required, change and test before adoption. Install trust in the client JVM and verify hostname checks on both Sentinel and data connections. Validate the full TLS path in DEV before UAT. Do not disable certificate validation. Plan certificate and credential rotation with a staged procedure covering persisted Sentinel state. Updating one Secret alone is insufficient.

## Spring Boot 3.x and Lettuce

Merge app/client-fragment.yaml into the existing client Deployment spec.template. Replace the container name, keep existing labels and env and preserve all original application settings. Do not directly apply this fragment. Add app/application-redis-ha.yml to Spring config locations and append redis-ha to active profiles. The application and Secret must be in backend. Set FC_HA_TLS consistently with the chosen region. Keep database index, serializers, TTLs, key prefixes and token secrets unchanged. Remove standalone URL overrides. With kubectl diff and kubectl apply use the full reviewed application deployment file and explicit kubeconfig/context/namespace. Do not dump Secret diffs in logs.

Confirm Boot actually creates the Lettuce factory. Search for manual RedisStandaloneConfiguration, LettuceConnectionFactory, Redisson, RedisClient.create, @Bean definitions and separate Pub/Sub clients. Manual clients must explicitly use the same Sentinel nodes, both username/password pairs, primary-only reads and TLS settings. Validate the actual driver resolves advertised pod FQDNs, rotates the connection on promotion, and resubscribes. A standalone connection factory can silently ignore this profile. Test from an application pod, not just the local Redis CLI. Keep app liveness independent of transient Redis failures.

## Restore existing sessions during an approved maintenance window

1. Rehearse with synthetic sessions first. Use a fresh staged installation for migration. Demo claims cannot be reused directly. The launcher refuses existing claims. Have the storage team retain/export the demo volumes and approve removal of only demo objects/claims or use another isolated environment. Never delete volumes holding authoritative data. For real data require TLS on the new stack. Use the same config and script verification procedure as START-HERE.md. Use commands below in Windows CMD with CFG and CTX set to the exact verified values for the intended environment. The launcher example uses DEV. Change every DEV argument consistently for subsequent regions.
2. Record application manifests, replica counts, source endpoint, current settings and rollback owner. Verify exactly one authoritative source. Drain traffic and stop all writers, consumers, background tasks, rescheduled jobs and autoscaling that could reactivate them. Keep old Redis running. Record a known synthetic session's existence and remaining TTL, key counts by DB and current LASTSAVE. Verify snapshot memory and disk headroom.
3. The example assumes the supplied source layout, local CLI access and tar in both containers. Use approved authentication if needed. Replace SOURCEPOD with the actual pod. Use a restricted encrypted folder outside the project. Avoid CMD redirection for binary data.

~~~bat
set "SOURCEPOD=verified-source-pod"
set "K=kubectl --kubeconfig "%CFG%" --context "%CTX%" -n backend"
%K% get endpointslices -l kubernetes.io/service-name=redis-service -o wide
%K% get pod %SOURCEPOD% -o wide
%K% exec %SOURCEPOD% -- redis-cli INFO keyspace
%K% exec %SOURCEPOD% -- redis-cli LASTSAVE
%K% exec %SOURCEPOD% -- redis-cli BGSAVE
~~~

4. Require successful BGSAVE, newer LASTSAVE, rdb_bgsave_in_progress:0 and rdb_last_bgsave_status:ok. Stop if any write is unexplained. Check every command individually. If tar is absent, use an approved backup transport. Do not write the snapshot into the scripts folder.

~~~bat
%K% exec %SOURCEPOD% -- redis-cli LASTSAVE
%K% exec %SOURCEPOD% -- redis-cli INFO persistence
pushd "E:\RestrictedBackup"
%K% cp %SOURCEPOD%:/data/dump.rdb frozen.rdb -c redis
%K% cp frozen.rdb fc-ha-0:/data/dump.rdb -c redis --no-preserve
popd
ha.cmd DEV restore
~~~

5. Restore validates RDB, starts a Unix-socket-only Redis, loads the snapshot before enabling AOF, waits for AOF rewrite and shuts the seed process down. Require Seed ready and reconcile key counts allowing legitimate TTL expiry. Never overwrite an existing AOF with dump.rdb. Keep the protected backup according to retention policy.

~~~bat
ha.cmd DEV start
ha.cmd DEV status
~~~

6. Require fc-ha-0 as initial primary, two replicas, converged offsets while idle, healthy persistence and matching test-session TTLs. Migrate every Redis consumer together while ingress remains closed. Do not allow concurrent writes to both datasets. Check old connections. Verify a controlled existing test session, new MFA, logout, JTI replacement, OTP replay protection, role updates and Pub/Sub reconciliation. Reopen only when the new stack is authoritative. A test login writes data and must be included in the rollback decision.

## Failure and rollback

Before new authoritative writes, keep or restore all clients on the old source and verify its health before resuming. After new writes, freeze again and keep the HA dataset authoritative. Repair forward or transfer a verified current export to a clean target. Never reconnect blindly to stale sessions or reverse revocations. If authentication state cannot be reconciled, require reauthentication for affected sessions. Do not retire the old system until backup and recovery tests pass.

Use bounded retries only for idempotent reads or explicitly deduplicated operations. Separate Redis unavailable (503, preserve browser credentials, deny protected access) from verified invalid credentials (401). Never accept a session on cache failure. Do not blindly replay MFA or OTP consumption. Asynchronous failover can lose recent revocations, OTP use and session creation. If these may never be lost, enforce them in a durable transactional authority. A live Redis outage can interrupt login even with Sentinel.

## Promotion gate for UAT and production

- Use separate config/UAT.cmd and config/PROD.cmd with independently verified API, UID, credentials, certificate and storage. Each target must match backend and cluster.local assumptions. Edit the manifest for that environment before install if storage, service account, images or sizing differ. Do not reuse the UAT-labeled configuration as DEV. Run check, install, pods, verify, restore, start, status in order. Demo and switch are blocked outside DEV. Existing namespaces with no source data require a validated empty RDB via restore, not a demo.
- Test a real single-worker outage in isolated DEV under operator supervision. Confirm promotion, returning old primary as replica, AOF restart, DNS changes, full resync, unchanged TTLs, fail-closed partition behavior, memory pressure, backup recovery and recovery from missed Pub/Sub. Test with the actual client and approved TLS certificate. Do not intentionally interrupt shared traffic.
- Measure 50,000 arrivals over 60 seconds with representative LDAP/MFA traffic. Track login p95/p99, session losses, errors and recovery time. Alert on role changes, unavailable quorum, replica lag, OOM, NOREPLICAS, disk space, AOF/RDB errors, ACL errors, pod restarts and certificate expiry. Define acceptable RTO/RPO with the application owner.
- Back up off-cluster and prove restore regularly. OnDelete means pod template changes require controlled replacement. Use versioned ConfigMaps for changes, stage replicas one at a time, validate recovery after each, perform an approved primary handover and update the former primary last. PDB does not protect against arbitrary pod deletion. Never force-delete a potentially running primary. No liveness restart loop is enabled during gated startup. Monitor hung processes and test supervisor procedures.
- Keep the exact tested manifests, scripts, change records and image digest under source control. Never commit credential files, kubeconfigs, snapshots or private keys. Do not use kubectl apply on the old deployment to convert it in place.

References: [Redis Sentinel](https://redis.io/docs/latest/operate/oss_and_stack/management/sentinel/), [replication](https://redis.io/docs/latest/operate/oss_and_stack/management/replication/), [ACL](https://redis.io/docs/latest/operate/oss_and_stack/management/security/acl/), [TLS](https://redis.io/docs/latest/operate/oss_and_stack/management/security/encryption/), [Spring Boot](https://docs.spring.io/spring-boot/3.3/appendix/application-properties/index.html).
