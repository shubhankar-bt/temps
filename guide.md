# FinCore production incident | Druid and network on-call handoff

**Impact:** Drill-down data appears intermittently. A failed lookup can be mistaken for an empty result. Treat affected results as unavailable until reconciled. No further operator test loop is requested.

## Contain now

- Incident owner: pause affected reports or display “Data temporarily unavailable”. Do not present failures as zero balances. Use a reconciled, timestamped reporting source only if already approved.
- Leave both Brokers running. Neither is a verified failover target. Do not repeat the TLS override, increase timeouts, clear caches or restart nodes as a trial.
- Broker 1 (.86) has a temporary druid.sql.planner.awaitInitializationOnStart=false setting. It can listen before SQL schemas are ready. The earlier client TLS 1.2 trial caused protocol_version alerts and was rolled back. Preserve current state until a validated recovery path exists.

## One coordinated investigation by service owners

**31 December 2026, 12:34:20–12:35:30 UTC (18:04:20–18:05:30 IST).** Correlate existing Broker 2 (.87) and Historical (.97–.101, TCP 8284) telemetry. All addresses share 10.190.224. The three SQL requests below each logged a 10,000 ms handshake timeout. Peer lists in the extract are deduplicated and cannot assign each failure to a single server.

| SQL query ID | Elapsed |
|---|---:|
| 43d95a80-fb78-4cae-a8b9-ec7ddc790957 | 20,464 ms |
| faad4378-e415-4b19-89f6-3b9f7a49e9b0 | 10,150 ms |
| ae6549bb-d01e-4288-97ae-619a64361af0 | 10,067 ms |

Network and Druid owners should jointly identify the first missing handshake exchange using matching connection tuples and timestamps. If historical telemetry is insufficient, collect synchronized endpoint evidence during normal failing traffic under production controls. Distinguish loss in transit from a stalled TLS endpoint before changing settings. Validate any correction on an isolated path with rollback available.

Broker 1 also returned object lookup failures in 1–2 ms. PRODUCT_WISE had 264/264 available segments in the earlier snapshot. A known native query (8d047c28-8300-4a06-8aab-95c2d63cd500) timed out to .97. The missing GLIF local storage path is a separate recovery concern. Preserve surviving segment copies.

## Restore only after validation

Require successful schema refresh on each serving Broker, repeated uncached reads over fresh connections and after idle periods, and matching Dashboard totals and drill-down results through normal routing against a trusted financial reference. Check for new errors during representative load. One successful query is insufficient. Remove the temporary startup override only after metadata refresh is reliable and another validated Broker can cover the restart.
