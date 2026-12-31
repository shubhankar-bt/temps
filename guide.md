# FinCore Druid recovery | 1 Broker and 4 Historicals

**Start in Druid Console, then SSH to the active Broker.** Run one box at a time. Use Bash on the Druid hosts. If an old paste is waiting for input, press Ctrl+C first. Keep the same Broker shell for steps 2–3. The checks make no configuration changes.

**One Broker means a restart can interrupt all SQL traffic.** Keep it running while collecting evidence. Do not stop a Historical until replica coverage is verified. Four running servers alone do not prove that all data is available.

| Evidence | Interpretation |
|---|---|
| Dashboard HTTP 500 at 2026-12-31 06:31:48 UTC and Console LIMIT 10 both named .98:8284 | The failure also occurs outside Spring Boot. |
| A separate Broker metadata refresh trace named .101:8284 and ended with a 10,000 ms TLS handshake timeout | The handshake timed out. The trace does not tell us whether the JVM, peer or network stalled. |

Those addresses are historical evidence. Use only current service registrations below. The earlier schema lookup errors and retries still need independent correlation.

## 1. Console → Query, SQL native engine

Run this with an account allowed to see all servers. Keep the result.

```sql
SELECT "server_type", "host", "tls_port", "server" FROM sys.servers WHERE UPPER("server_type") IN ('BROKER','HISTORICAL') ORDER BY 1, 2
```

Expect one Broker and four Historicals. Confirm against Services and the deployment inventory. If discovery differs, check registrations, startup logs and the Router’s chosen Broker first. If tls_port is -1 or the advertised address differs from the listener, verify the intended TLS configuration before testing. Record the installed Druid version from Console status.

Check coverage across **all** published, active, non-realtime segments. This is metadata only.

```sql
SELECT "datasource", COUNT(*) AS active_segments, SUM(CASE WHEN "is_available" = 0 THEN 1 ELSE 0 END) AS unavailable, SUM(CASE WHEN "num_replicas" < 2 THEN 1 ELSE 0 END) AS below_two FROM sys.segments WHERE "is_active" = 1 AND "is_published" = 1 AND "is_realtime" = 0 GROUP BY "datasource" ORDER BY 3 DESC, 4 DESC
```

If any segments are unavailable, check Coordinator load queues, capacity, tier rules and missing servers first. Restore the expected replicas and wait for availability. If a datasource is missing entirely, compare with the Coordinator inventory. If below_two is positive, treat Historical restarts as unsafe until copies on other healthy Historicals are verified for every affected segment.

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

If journald is empty, use step 5. Record UTC, peer, deepest cause, SQL and native query IDs when available. If **fresh** failures name an address outside the four, check stale discovery, routing and host aliases before changing pool settings.

## 3. Active Broker shell — compare all four paths

Edit **one line** using the four host and TLS port pairs from step 1 in the form host:port. Use the identities the Broker connects to. These examples are placeholders.

```bash
HIST=('HOST1:PORT' 'HOST2:PORT' 'HOST3:PORT' 'HOST4:PORT')
```

Confirm four correct entries before continuing. Use the approved internal CA PEM bundle if curl does not already trust it. Leave the next setting empty for system trust or put the verified local PEM path inside the quotes. Do not use a JKS file here.

```bash
printf '%s\n' "${HIST[@]}"
```

```bash
CA=''
```

Run the next line once. It sends one unauthenticated health request per server, sequentially. If mutual TLS is mandatory use the approved mTLS monitoring client instead. Do not disable verification or send an application password.

```bash
check_hist() { local peer; local -a opts=(); if [[ ${#HIST[@]} != 4 || "${HIST[*]}" == *:PORT* ]]; then echo 'Set four real endpoints first'; return 1; fi; if [[ -n "$CA" ]]; then opts=(--cacert "$CA"); fi; for peer in "${HIST[@]}"; do date -u; echo "$peer"; curl -q -sS "${opts[@]}" --connect-timeout 12 --max-time 15 -o /dev/null -w 'HTTP=%{http_code} DNS=%{time_namelookup} TCP=%{time_connect} TLS=%{time_appconnect} firstByte=%{time_starttransfer} total=%{time_total}\n' "https://$peer/status/health" || echo "curl exit=$?"; done; }; check_hist
```

Times are cumulative seconds. For a completed direct connection, TLS minus TCP approximates handshake duration. A zero TLS time on a failed request does not mean an instant handshake. Check that curl uses the same approved network path as Druid, including any proxy. Curl and Java may use different trust stores.

| Result | Next action |
|---|---|
| HTTP 200, 401, 403 or 404 | TLS completed to the responder. Only 200 suggests the health route succeeded. Verify the actual SQL separately. |
| Exit 7 or timeout before TCP completes | Verify address, listener, route and firewall in step 4. |
| TCP completes, then TLS stalls or exit 28 before handshake completion | Compare the peer and Broker for pauses, CPU pressure and packet loss at the same UTC second. Exit 28 after TLS points to an HTTP response delay. |
| Exit 60 or 77 | Check CA chain, identity or local CA file. A curl trust error alone cannot establish a Java trust problem. |
| Only one slow path | Start with that Historical and its network path. |
| All four slow together | Check the single Broker and shared network first. |
| All fast while Java still fails | Correlate Broker JVM pauses, Java trust configuration, pooled connections and the actual peer in the stack trace. |

Repeat once during a failure using the same shell. Four successes do not exclude intermittent failure.

```bash
check_hist
```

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

**Close only after** all four expected paths work, intended segment coverage is restored, representative queries return correct data and the same errors do not recur during the agreed observation window. If unresolved, capture the following in the internal ticket. Redact credentials, tokens and financial values.

| Peer | UTC | TCP / TLS / total seconds | HTTP or curl exit | Deepest Java cause | GC, drops or restart |
|---|---|---|---|---|---|
| Historical 1 of 4 | | | | | |
| Historical 2 of 4 | | | | | |
| Historical 3 of 4 | | | | | |
| Historical 4 of 4 | | | | | |

Include the Broker hostname, installed version, relevant sanitized settings and SQL query IDs. Row numbers above are inventory positions, not host suffixes.

### Apache Druid references

[SQL system tables](https://druid.apache.org/docs/latest/querying/sql-metadata-tables/) · [Configuration](https://druid.apache.org/docs/latest/configuration/) · [TLS](https://druid.apache.org/docs/latest/operations/tls-support/) · [Simple SSLContext](https://druid.apache.org/docs/latest/development/extensions-core/simple-client-sslcontext/)
