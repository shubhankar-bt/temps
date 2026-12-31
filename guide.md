# FinCore Druid recovery | 1 Broker and 5 registered Historicals

**Start in Druid Console, then SSH to the active Broker.** Run one box at a time. Use Bash on the Druid hosts. If an old paste is waiting for input, press Ctrl+C first. Each step 3 command runs independently. The checks make no configuration changes.

**One Broker means a restart can interrupt all SQL traffic.** Keep it running while collecting evidence. Do not stop a Historical until replica coverage is verified. Five registered servers alone do not prove that all data is available.

| Evidence | Interpretation |
|---|---|
| Dashboard HTTP 500 at 2026-12-31 06:31:48 UTC and Console LIMIT 10 both named .98:8284 | The failure also occurs outside Spring Boot. |
| A separate Broker metadata refresh trace named .101:8284 and ended with a 10,000 ms TLS handshake timeout | The handshake timed out. The trace does not tell us whether the JVM, peer or network stalled. |

Those addresses are historical evidence. Use only current service registrations below. The earlier schema lookup errors and retries still need independent correlation.

## Start here after the 31 December checks

The latest [sms](sms) snapshot lists **10.190.224.86:8283** and **10.190.224.97 through .101 on 8284**. Five registrations can coexist with only four responding servers. Verify each path. The old four-entry check was incorrect.

| Reported scope | Unavailable / active | Meaning |
|---|---:|---|
| PRODUCT_WISE | 0 / 264 | No segment below two replicas in this snapshot. Broker calls can still fail. |
| GLIF | 409 / 3075 | Check load rules and pending loads before relying on totals. |
| CBS_INVTOGL | 308 / 308 | No available segments in this result. |
| CBS_GLCCINV, TESTDATA, CBS_GLCCGEN, CBS_GLCCCTA, TXNS_WISE | 2 / 2 each | Confirm intended retention with the data owner. |

**727 unavailable across seven datasources** does not prove disk exhaustion or data loss. Keep availability and TLS investigations separate. Both filtered Broker journal searches returned no matches.

**Next run** the capacity query immediately below, then section 2A and section 3 on fcproddruidbroker1. Return the capacity table, log filenames and five per-host outcomes with UTC times. Redact secrets. If the server list changed, repeat section 1 first and adjust the target list.

### Capacity — Druid Console SQL

```sql
SELECT "host", "tier", ROUND("current_size" / 1073741824.0, 2) AS used_gib, ROUND("max_size" / 1073741824.0, 2) AS capacity_gib, ROUND(100.0 * "current_size" / NULLIF("max_size", 0), 2) AS used_pct FROM sys.servers WHERE UPPER("server_type") = 'HISTORICAL' ORDER BY 5 DESC
```

Compare each tier’s configured segment capacity with actual free disk in section 5. In the Console inspect Coordinator load queues, failed loads, replication targets and rules for GLIF and CBS_INVTOGL. If replicas are required and capacity is insufficient, restore approved capacity in the affected tier. If capacity is available, investigate load failures and deep storage access. Recheck coverage after queues settle. Do not change retention to clear the count.

## 1. Console → Query, SQL native engine

Run this with an account allowed to see all servers. Keep the result.

```sql
SELECT "server_type", "host", "tls_port", "server" FROM sys.servers WHERE UPPER("server_type") IN ('BROKER','HISTORICAL') ORDER BY 1, 2
```

The snapshot showed one Broker and five Historicals. Confirm against Services and the deployment inventory. If discovery differs, check registrations, startup logs and the Router’s chosen Broker first. If tls_port is -1 or the advertised address differs from the listener, verify the intended TLS configuration before testing. Record the installed Druid version from Console status.

Check coverage across **all** published, active, non-realtime segments. This is metadata only.

```sql
SELECT "datasource", COUNT(*) AS active_segments, SUM(CASE WHEN "is_available" = 0 THEN 1 ELSE 0 END) AS unavailable, SUM(CASE WHEN "num_replicas" < 2 THEN 1 ELSE 0 END) AS below_two FROM sys.segments WHERE "is_active" = 1 AND "is_published" = 1 AND "is_realtime" = 0 GROUP BY "datasource" ORDER BY 3 DESC, 4 DESC
```

If any segments are unavailable, check Coordinator load queues, capacity, tier rules and missing servers first. Restore the expected replicas and wait for availability. If a datasource is missing entirely, compare with the Coordinator inventory. If below_two is positive, treat Historical restarts as unsafe until copies on other healthy Historicals are verified for every affected segment.

## 2A. Broker log directory — start here on .86

The previous prompt showed a directory called log. Verify its full path, list the latest files, then check unfiltered systemd output.

```bash
pwd
```


```bash
ls -lhtr | tail -n 30
```


```bash
journalctl -u druid-broker.service --since '30 minutes ago' --utc --no-pager -o short-iso | tail -n 20
```

If you see only service startup or no entries, use the file search in section 5. For the 06:31 incident the original Broker may differ from today's active host.

## 2. Active Broker shell — capture failures before touching services

```bash
hostname -f && date -u
```

```bash
systemctl list-units --type=service --all --no-pager --plain | grep -i druid
```

Use the actual unit shown for this Broker. The following boxes assume druid-broker.service. Replace it if necessary. Ignore dbus-broker.

```bash
journalctl -u druid-broker.service --since '30 minutes ago' --utc --no-pager -o short-iso | grep -Ei -C 2 'Faulty channel|Failed to handshake|Handshake did not complete|Caused by:|PKIX|SSLHandshake|Connection refused|Connection reset|OutOfMemory|metadata.*refresh|Pause Full' | tail -n 120
```

For the original Dashboard incident, use this fixed window. No match may mean expired logs or a different Broker at that time.

```bash
journalctl -u druid-broker.service --since '2026-12-31 06:29:00 UTC' --until '2026-12-31 06:34:00 UTC' --utc --no-pager | grep -Ei -C 3 'Faulty channel|Failed to handshake|Handshake did not complete|Caused by:|PKIX|SSLHandshake|Connection refused|Connection reset|OutOfMemory|metadata.*refresh|Pause Full' | tail -n 100
```

If journald is empty, use step 5. Record UTC, peer, deepest cause, SQL and native query IDs when available. If **fresh** failures name an address outside the registered set, check stale discovery, routing and host aliases before changing pool settings.

## 3. Broker .86 — test the five registered peers

Run from the active Broker. A missing nc tool is not a network failure. Continue with curl.

**A. TCP connection only**

```bash
for i in 97 98 99 100 101; do echo "10.190.224.$i:8284"; nc -vz -w 5 "10.190.224.$i" 8284; done
```

**B. TLS and HTTP timing** — no credentials. Each connection has a 15-second total limit. Use the approved mTLS client instead if client certificates are mandatory.

```bash
for i in 97 98 99 100 101; do date -u; echo "10.190.224.$i:8284"; curl -q -sS --connect-timeout 12 --max-time 15 -o /dev/null -w 'HTTP=%{http_code} TCP=%{time_connect} TLS=%{time_appconnect} firstByte=%{time_starttransfer} total=%{time_total}\n' "https://10.190.224.$i:8284/status/health" || echo "curl exit=$?"; done
```

If the system CA bundle lacks the internal CA, repeat B with --cacert followed by the approved PEM file path after curl -q. Do not disable verification.

**C. Optional OpenSSL check** if curl is missing or timing out. This measures elapsed process time, including shutdown. It checks IP identity and requires a trusted CA. Exit 124 indicates the external time limit, so check whether the handshake already succeeded before interpreting it.

```bash
for i in 97 98 99 100 101; do echo "10.190.224.$i:8284"; time timeout 15 openssl s_client -connect "10.190.224.$i:8284" -verify_ip "10.190.224.$i" -verify_return_error -brief </dev/null; echo "exit=$?"; done
```

**Reading curl output.** Times are cumulative seconds. For a completed direct connection, TLS minus TCP approximates handshake duration. A zero TLS time on a failed request does not mean an instant handshake. Check that curl uses the same approved network path as Druid, including any proxy. Curl and Java may use different trust stores.

| Result | Next action |
|---|---|
| HTTP 200, 401, 403 or 404 | TLS completed to the responder. Only 200 suggests the health route succeeded. Verify the actual SQL separately. |
| Exit 7 or timeout before TCP completes | Verify address, listener, route and firewall in step 4. |
| TCP completes, then TLS stalls or exit 28 before handshake completion | Compare the peer and Broker for pauses, CPU pressure and packet loss at the same UTC second. Exit 28 after TLS points to an HTTP response delay. |
| Exit 60 or 77 | Check CA chain, identity or local CA file. A curl trust error alone cannot establish a Java trust problem. |
| Only one slow path | Start with that Historical and its network path. |
| All five slow together | Check the single Broker and shared network first. |
| All fast while Java still fails | Correlate Broker JVM pauses, Java trust configuration, pooled connections and the actual peer in the stack trace. |

Repeat B once during a failure. Five successes now cannot exclude intermittent failure.

## 4. Each affected Historical, then one healthy comparison

Use the real port from step 1 if different from 8284. Check the host name inside SSH. The Historical unit below was seen in the original terminal.

```bash
hostname -f && date -u
```

```bash
systemctl show druid-historical.service -p ActiveState -p MainPID -p NRestarts -p ExecMainStartTimestamp
```

```bash
ss -lnt 'sport = :8284'
```

```bash
ss -Hant 'sport = :8284' | awk '{print $1}' | sort | uniq -c
```

```bash
journalctl -u druid-historical.service --since '30 minutes ago' --utc --no-pager | grep -Ei -C 2 'Faulty channel|Failed to handshake|Handshake did not complete|Caused by:|PKIX|SSLHandshake|Connection refused|Connection reset|OutOfMemory|metadata.*refresh|Pause Full|Jetty|RejectedExecution|Broken pipe' | tail -n 100
```

If the expected listener is missing, inspect startup errors and the configured bind address before restoring the service. A listener alone does not prove the JVM responds.

## 5. Broker and affected Historicals — resources and configuration

Run during the delay. Compare with retained GC, CPU, heap, direct memory, disk latency and retransmission graphs at the failure timestamp.

```bash
uptime && free -h
```

```bash
vmstat 1 5
```

```bash
df -hT -l
```

```bash
ps -C java -o pid,etime,pcpu,pmem,rss,nlwp
```

```bash
command -v iostat && iostat -xz 1 3
```

```bash
ss -s
```

```bash
journalctl --utc --since '30 minutes ago' _TRANSPORT=kernel --no-pager | grep -Ei 'oom|out of memory|killed process|link down|reset|I/O error'
```

Locate service directories and actual files. Missing tools or permissions should be recorded. If paths differ, use the deployment inventory. Avoid printing entire environment or property files.

```bash
systemctl show druid-broker.service druid-historical.service -p Id -p LoadState -p WorkingDirectory -p FragmentPath -p StandardOutput
```

```bash
find /opt/druid /etc/druid /var/log/druid /usr/local/druid -maxdepth 6 -type f \( -name '*runtime.properties' -o -iname '*log*' \) -print 2>/dev/null | head -n 60
```

Replace LOG_FILE with the incident-day file. Repeat for rotated gzip files where needed.

```bash
zgrep -Ei -C 3 'Faulty channel|Failed to handshake|Handshake did not complete|Caused by:|PKIX|SSLHandshake|Connection refused|Connection reset|OutOfMemory|metadata.*refresh|Pause Full' 'LOG_FILE' | tail -n 100
```

Replace ACTIVE_FILE with the full active path. Run once on common.runtime.properties and once on this role’s runtime.properties. Confirm launch overrides with the deployment owner. This filter excludes password settings.

```bash
grep -En '^[[:space:]]*druid\.(host|tlsPort|enableTlsPort|broker\.http\.(connectTimeout|readTimeout|unusedConnectionTimeout|numConnections|numMaxThreads)|server\.http\.(numThreads|maxIdleTime)|client\.https\.(trustStorePath|trustStoreType|protocol)|server\.https\.(keyStorePath|keyStoreType|requireClientCertificate))[[:space:]]*=' 'ACTIVE_FILE'
```

## 6. Apply only the correction supported by evidence

**No cluster-wide tuning is required to run this guide.** A 10-second handshake timeout is insufficient evidence for changing any timeout. Match the deployed Druid release and configuration provider before making a change.

| Confirmed finding | Correction and verification |
|---|---|
| Broker sees a retired peer or the wrong port | Reconcile the service inventory with discovery and the actual listener. Correct the affected role’s advertised host and TLS port in its managed configuration. Check druid.host, druid.enableTlsPort and druid.tlsPort. Recheck sys.servers. Do not manually delete ZooKeeper entries. |
| No TCP path to a valid listener | Have networking restore the approved Broker-to-peer route and TCP rule for the advertised TLS port. Compare both ends for drops and resets. Repeat step 3. |
| Java logs show PKIX, expiry or SAN mismatch | Have PKI install the complete valid server chain covering the advertised identity. For the simple SSLContext extension, verify druid.client.https.trustStorePath and trustStoreType on the Broker against its approved CA store. Historical server identity uses druid.server.https.keyStorePath and keyStoreType. For mTLS validate client identity and server trust too. Preserve hostname verification and secret references. |
| JVM pauses or exhausted workers coincide with failures | Reduce overlapping heavy jobs through approved scheduling. Verify headroom for heap, direct memory and OS page cache before resizing. Compare pauses and TLS timings after load returns. |
| Disconnects only on reuse after a measured idle cutoff | Check the deployed version’s druid.broker.http.unusedConnectionTimeout. Keep it below both the verified path idle cutoff and druid.broker.http.readTimeout. Only for a confirmed 60-second cutoff with a longer read timeout, an example is druid.broker.http.unusedConnectionTimeout=PT50S. This does not fix a slow fresh handshake. |
| Fresh TLS connections time out without certificate errors | Correlate broker and peer CPU, GC, I/O threads and network retransmissions. Escalate with timestamps and the two endpoints if unresolved. Avoid speculative pool increases. |

**Timeout distinction.** The current reference describes druid.broker.http.connectTimeout as connection establishment and druid.broker.http.readTimeout as reads. Neither description proves what controls the observed TLS timer in this installation. Do not add an undocumented handshake property. Keep existing values until the installed version and cause are verified.

### Change and rollback procedure

1. Record the current managed configuration revision, effective values, service version and health baseline. Preserve the prior certificate and truststore references in the secure deployment system. Keep secrets out of GitHub.
2. Apply one reviewed correction through the existing deployment process. For a shared common file, check which roles inherit it before rollout. Network fixes may require no Druid restart.
3. If a Historical needs a restart, verify another healthy copy of every affected segment, including other datasources. Use the approved maintenance procedure for one host only. Wait for its segments to reload and baseline coverage to recover before proceeding.
4. If the sole Broker must restart, first bring a validated standby into routing or arrange an approved outage. Confirm the new Broker can see the datasource and serve the representative query before shifting traffic.
5. If registrations disappear, unavailable segments increase, TLS fails or query results change unexpectedly, stop rollout. Restore the prior revision and trust references through the same process, respecting the same availability gates. Repeat steps 1 and 3, then verify below.

## 7. Verify through the production route

Run each SQL box in the Console. The first checks SQL availability, the second reproduces the original limited query. It may still involve many segments. Run once initially.

```sql
SELECT 1
```

```sql
SELECT * FROM "PRODUCT_WISE" LIMIT 10
```

Repeat the affected YSA dashboard operation for 19 May 2026 and one known populated date through the application. Compare codes and totals with a trusted report. HTTP 200 alone can hide an empty fallback. Record the query ID and UTC timestamp for each failure. Check Broker metadata refresh logs again after normal load and an idle period.

**Close only after** all five expected paths work, intended segment coverage is restored, representative queries return correct data and the same errors do not recur during the agreed observation window. If unresolved, capture the following in the internal ticket. Redact credentials, tokens and financial values.

| Peer | UTC | TCP / TLS / total seconds | HTTP or curl exit | Deepest Java cause | GC, drops or restart |
|---|---|---|---|---|---|
| 10.190.224.97:8284 | | | | | |
| 10.190.224.98:8284 | | | | | |
| 10.190.224.99:8284 | | | | | |
| 10.190.224.100:8284 | | | | | |
| 10.190.224.101:8284 | | | | | |

Include the Broker hostname, installed version, relevant sanitized settings and SQL query IDs.

### Apache Druid references

[SQL system tables](https://druid.apache.org/docs/latest/querying/sql-metadata-tables/) · [Configuration](https://druid.apache.org/docs/latest/configuration/) · [TLS](https://druid.apache.org/docs/latest/operations/tls-support/) · [Simple SSLContext](https://druid.apache.org/docs/latest/development/extensions-core/simple-client-sslcontext/)
