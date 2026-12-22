# FinCore Redis HA • Windows CMD

Use this package for a fresh installation. The first rehearsal creates a separate Redis system with synthetic data. It never changes redis-service, redis-deployment, existing clients or their session keys. Never mix the earlier package with this one. No PowerShell, Helm, Bash on Windows or separate templating tool is needed. The Linux .sh files run **inside the Redis containers**. Keep them LF and do not save credentials in this folder.

## Before using this public copy

In a private working copy replace both `replace-me.invalid/redis-server:replace-me` entries in redis-ha.yaml with the approved Redis image pinned by digest. Replace `replace-me-storage-class` in redis-ha.yaml and ha.cmd with the same verified storage class. Keep private settings and filled-in config files out of Git.

## 1. Verify DEV

Open cmd.exe in the extracted folder. Use an absolute file path and a context that your infrastructure team confirms is DEV. Your sample has UAT in the name. Verify both the API and backend UID against trusted environment records. Do not use UAT credentials for DEV.

~~~bat
set "CFG=E:\path to\dev-kubeconfig"
kubectl --kubeconfig "%CFG%" config get-contexts
set "CTX=your-confirmed-dev-context"
kubectl --kubeconfig "%CFG%" --context "%CTX%" config view --minify -o jsonpath="{.clusters[0].cluster.server}"
kubectl --kubeconfig "%CFG%" --context "%CTX%" get namespace backend -o jsonpath="{.metadata.uid}"
notepad config\DEV.cmd
~~~

Fill in CFG, CTX, API, NSUID and KEYDIR in the file. KEYDIR is an absolute private folder outside the project. Save it. Choose a simple path without CMD metacharacters. The launcher checks this identity before every action. If DEV/UAT/PROD share a cluster and namespace, stop. These names require separate cluster/namespace targets.

~~~bat
ha.cmd DEV check
~~~

This runs read-only queries and a server-side creation dry run. Confirm three eligible worker nodes, Redis image access via redis-sa, namespace backend, DNS suffix cluster.local, storage class replace-me-storage-class and three 5Gi RWO claims. Require 750m CPU and 960Mi memory requests plus the existing Redis. Verify UID/GID 10001 and fsGroup, network policy enforcement, pod DNS and TCP 6379/26379. Check there is no old fc-ha installation or broad Service selector. Server dry run cannot check registry access, PVC binding or runtime compatibility. See OPERATIONS.md before live use.

## 2. Prepare credentials

Use the company password manager to generate **two different random 32-byte secrets** each encoded as 64 lowercase hexadecimal characters (0–9, a–f). Save in KEYDIR as admin.txt and app.txt, exactly 64 bytes each, ASCII without trailing newline/BOM. Do not type credentials in commands or share them. Use restricted NTFS permissions. For example, KEYDIR may be E:\Private\RedisDev. The launcher reads these files into separate Kubernetes Secrets. Applications receive only the application Secret.

DEV defaults to TLS off for synthetic data only on an isolated approved network. If DEV requires TLS, set TLS=on before install and use the certificates described in OPERATIONS.md. UAT and PROD enforce TLS. Never change TLS mode on existing persisted Sentinel configuration in place.

## 3. Create the new pods

~~~bat
ha.cmd DEV install
ha.cmd DEV pods
~~~

Type DEV-install when prompted. Wait for three Running pods, one per worker, and three Bound claims. Initially 0/2 Ready is expected. Check the original redis-service endpoints still point only to the old Redis. Run the next command once staging is complete.

~~~bat
ha.cmd DEV verify
~~~

All three pods must say verified. If installation fails, stop and inspect. Create-only commands deliberately refuse to overwrite existing objects. Do not run install twice. The original system remains separate.

## 4. Start an isolated demo OR restore data

**For the first synthetic DEV test only**, run the following. This initializes empty data on a fresh claim. To preserve any existing sessions in the new system, skip demo and use the restore path in OPERATIONS.md on fresh claims.

~~~bat
ha.cmd DEV demo
~~~

Confirm DEV-demo. Wait for 2/2 Ready on all pods. Allow up to a minute for discovery.

~~~bat
ha.cmd DEV status
~~~

Check for one primary, two linked replicas, two other Sentinels per monitor, healthy persistence and application authentication. Compare offsets after writes settle. First primary should be fc-ha-0. Investigate unexpected promotion before proceeding. Status runs from fc-ha-0 and requires all pods online. A failed status during a node outage does not by itself mean data service is down.

## 5. Test a real promotion only in the isolated demo

~~~bat
ha.cmd DEV switch
ha.cmd DEV status
~~~

Confirm DEV-switch. This writes a five-minute synthetic key, checks both replicas, triggers SENTINEL FAILOVER, waits for a different primary and checks the value and remaining TTL. It is a real topology change. Never use switch with shared login traffic. Do not repeat a failed switch blindly.

## 6. Integrate one isolated Spring Boot client

Use app/application-redis-ha.yml and app/client-fragment.yaml as described in OPERATIONS.md. For plaintext DEV set FC_HA_TLS to "false" in the client fragment. Use separate test routing and test accounts. Never point normal DEV login or Gateway at the empty demo. Repeat the promotion with the test client and measure the disruption.

## Quick troubleshooting

The commands below assume CFG and CTX from step 1 still point to the verified target. They bypass the launcher checks. Do not share secrets or sensitive logs.

~~~bat
kubectl --kubeconfig "%CFG%" --context "%CTX%" -n backend describe pod fc-ha-0
kubectl --kubeconfig "%CFG%" --context "%CTX%" -n backend logs fc-ha-0 -c redis --tail=50
kubectl --kubeconfig "%CFG%" --context "%CTX%" -n backend logs fc-ha-0 -c sentinel --tail=50
kubectl --kubeconfig "%CFG%" --context "%CTX%" -n backend get events --sort-by=.metadata.creationTimestamp
~~~

Pending usually needs node, quota or storage checks. For ImagePullBackOff check registry and digest. For a failed exec verify /bin/sh and tool support. For DNS errors verify headless endpoints and DNS egress. Never restart all three pods together. A stage failure requires inspecting created resources and retaining all existing claims. The scripts do not uninstall or remove data.

## Validation scope

YAML parsing, shell syntax, CMD label checks, stubbed startup and promotion, missing AOF refusal and region guard tests were completed outside the cluster. Windows CMD, kubectl, this image, TLS, application connectivity and live recovery still require DEV execution.
