# Redis HA configuration for existing manual deployment manifests

Use this change in the original deployment YAML files used for manual releases. The UAT deployment resources were already patched live; there is no need to redeploy all running services again just to save these file changes.

## 1. Pod template label

Add the following label under the existing `spec.template.metadata.labels` map. Preserve all existing labels and deployment selectors. Do not add this label to an immutable Deployment selector.

~~~yaml
fc-ha-client: "true"
~~~

The Redis HA NetworkPolicy uses this pod label to allow application connections.

## 2. Environment variables

Add or update the following seven entries under the existing Redis-consuming application's container `spec.template.spec.containers[].env` list. If the container has an env list, append only the missing entries and replace conflicting entries; never create a second env list or duplicate variable names.

~~~yaml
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
~~~

Keep existing envFrom references, including config-redis where already used, until all old properties and dependencies are reviewed. Preserve the application profile, image, resource limits, probes and other settings. Do not configure a Redis URL or cluster mode that overrides Sentinel. For Help Service, the prepared migration removes its two direct standalone Spring Redis host/port environment entries once Sentinel-compatible factory behavior has been confirmed. Never add an automatic fallback to the old Redis. Do not change the standalone Redis settings of Airflow or Redis Vector.

Each region must have its own config-redis-ha and fc-ha-app in the application namespace, with that region's Sentinel endpoints and credentials. Verify the target namespace and Redis factory supports Sentinel. The current UAT configuration deliberately uses non-TLS internal Redis connections; review network isolation and production security requirements. No passwords should appear in deployment files or GitHub.

## 3. Which application files?

The following 16 UAT deployment resources have already been patched. Synchronize their corresponding original release manifests:

- analytics-deployment
- common-master-deployment
- common-request-deployment
- communication-deployment
- dashboard-deployment
- enquiry-service-deployment
- login-deployment
- notification-deployment
- process-status-deployment
- report-builder-deployment
- report-deployment
- template-config-deployment
- transactions-deployment
- user-deployment
- voucher-enquiry-service-deployment
- voucher-service-deployment

Also synchronize help-service-deployment after its separate migration is verified. Identify other FinCore Redis consumers, including Gateway or jobs, separately; do not apply to unrelated services.

## 4. Verify before next manual release

In the established PuTTY UAT session, substitute the actual path to each edited deployment file:

~~~bash
redis_uat_ctl apply --dry-run=server -f path/to/deployment.yaml -o name
~~~

Check the server dry-run output and compare the intended pod template with the existing live deployment. Verify the seven env references and label, image, profile, selectors, replica count, probes and resources. Review any diff locally; it may contain sensitive configuration. A dry run is not an application test and cannot confirm that a referenced Secret key exists or the Java factory uses Sentinel.

Only apply during the approved deployment window, using the normal manual procedure. Then verify rollout and application operations plus Redis HA status. There is no need to redeploy stable UAT workloads just because their saved manifests are corrected. Never overwrite the original YAML with a raw live Kubernetes export containing resourceVersion, UID, managedFields, status or secret values.

The original application YAML files are not available in this repository; this document is the merge template, not a claim that the original files were edited.
