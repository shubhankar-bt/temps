# Redis HA operations

Use the [PuTTY guide](guide.md) for commands. This is a fresh, side-by-side installation. Do not apply redis-ha.yaml directly, scale the old Deployment, or re-use claims from the earlier package.

## What changes

- One StatefulSet runs three Redis servers and three Sentinel sidecars on separate workers. The headless Service publishes pod addresses for discovery even before readiness. Applications must use Sentinel, never fc-ha:6379 as a round-robin endpoint.
- The launcher selects the verified namespace. The Kubernetes downward API supplies it to both servers and application pods. The namespace default service account has token automount disabled on these pods. Check its image-pull access. If policy requires a dedicated account, set serviceAccountName in your private manifest and adjust the launcher preflight together.
- Old standalone Redis remains independent. Its Service must never match the new fincore-redis=ha-v1 pods. Confirm the Redis source before exporting. No automatic data copy, cluster deployment, deletion or client rollout occurs from downloading this folder.
- One retained 5 GiB RWO claim per pod holds Redis and writable Sentinel state. Retaining a PVC does not protect its data if the PVC is deleted. Keep encrypted backups outside the cluster and test restoring them.

## Security boundary

Redis and Sentinel use plaintext TCP. Passwords, commands and session data can be observed by anyone able to inspect traffic. Authentication, ACLs and NetworkPolicy do not encrypt traffic. Use only where this is permitted and the network is appropriately protected. Kubernetes API TLS and kubeconfig settings remain unchanged.

The NetworkPolicy allows same-namespace HA peers and pods labeled fc-ha-client=true on 6379 and 26379. Verify CNI enforcement, additive policies, restrictions on setting labels, DNS egress and application egress. Test from a labeled client and verify an unrelated pod cannot connect. No NodePort, external IP or Ingress is needed.

Use unique random secrets per region. Restrict access to Kubernetes Secrets, PVCs, exec, logs, the jump host and backup media. Only the server pods receive fc-ha-auth. Clients get fc-ha-app. The fincore application ACL permits broad data operations across keys, including scripting. Review key and command permissions before production. Pub/Sub is limited to fincore:* by default. Review existing notifications and Spring Session event channels before deployment. Do not grant access to the internal Sentinel hello channel. Rotation requires coordinating persisted Sentinel credentials, server configuration and clients. Never simply overwrite the Secret on a running cluster.

## Health and limits

- Bootstrap waits for a persisted release marker and two matching Sentinel replies. A primary with no AOF manifest refuses startup. This check is not fencing. Keep independent backups. If a volume is lost or an entire cluster restarts, verify the authoritative data before permitting writes.
- Sentinels use quorum 2, failure detection 15 s and a 60 s failover timeout. There is no guaranteed login recovery time. Status requires three reachable members, both replicas discovered by every Sentinel and two online replicas within the Redis lag limit. Status executes from pod zero and can fail during a healthy two-member recovery.
- One healthy replica within 5 s is required for writes. Losing both replicas can cause NOREPLICAS. Asynchronous replication can lose acknowledged writes, including recent revocations. Protect strict OTP and revocation invariants in a durable transactional authority if loss is unacceptable.
- Keep application liveness independent of Redis. Temporarily deny protected requests on an outage, typically with 503, without deleting the browser session. Reserve 401 for confirmed invalid authentication. Retry only safe operations. Never replay the entire MFA flow after an ambiguous write.
- AOF every second, Redis maxmemory 384 MiB, noeviction and 16 MiB backlog are starting values. Review capacity for memory during fork, resync and AOF rewrite. Two pods must remain available for voluntary disruptions. Host anti-affinity does not ensure separate zones. OnDelete updates require replacing replicas one at a time and validating recovery before a controlled primary handover. Do not force-delete an active primary. There is no automatic liveness restart loop during staging. Monitor hung processes.
- Check disk space, error replies, failed persistence, replica lag, Sentinel peer count, OOMs, timeouts and login p99. Test real app failover, peak traffic, recovery from missed Pub/Sub, rollback and workload restarts in an approved environment. Recheck current image security patches before promotion.

## Rollback and troubleshooting

Before new authoritative writes, restore old client settings and replica counts, verify the original data and reopen traffic. After new writes, pause traffic and keep the HA dataset authoritative. Repair it or recover the current state into a clean target. Never send traffic back to stale revocation data. Require reauthentication for affected sessions if state cannot be reconciled. Retain the original system until sign-off.

For a partial install, review what exists before retrying. The installer uses create-only operations. Do not delete PVCs to bypass the checks. With the verified k function from step 1:

~~~bash
k get pods -l fincore-redis=ha-v1 -o wide
k get pvc
k describe pod fc-ha-0
k logs fc-ha-0 -c redis --tail=50
k logs fc-ha-0 -c sentinel --tail=50
k get events --sort-by=.metadata.creationTimestamp
~~~

0/2 before release is expected. For Pending check storage and worker capacity. For image errors confirm digest and registry permissions. For failures after release check pod DNS, credentials, disk, UID/GID 10001, fsGroup support, shell tools and Redis logs. Do not publish the output.

References: [Sentinel](https://redis.io/docs/latest/operate/oss_and_stack/management/sentinel/), [Redis security](https://redis.io/docs/latest/operate/oss_and_stack/management/security/), [Kubernetes NetworkPolicy](https://kubernetes.io/docs/concepts/services-networking/network-policies/).
