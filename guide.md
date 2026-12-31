# Next step | Compare Broker 1 and Historical 7

Use two hosts only. No more packet capture or query replay. Leave the sole Broker running.

## 1. Run these three boxes in order once on each host

First **fcproddruidbroker1 (.86)**, then **fcproddruidhist7 (.98)**. It reads the service JVM version, selected TLS overrides and active configuration files. No passwords or keys are requested.

```bash
host=$(hostname -s); echo "$host"; case "$host" in fcproddruidbroker1) unit=druid-broker.service ;; fcproddruidhist7) unit=druid-historical.service ;; *) unit= ;; esac; pid=""; if [ -n "$unit" ]; then pid=$(systemctl show "$unit" -p MainPID --value); fi; echo "PID=$pid"
```

Stop if the PID is blank or zero. Otherwise stay in this shell.

```bash
j=$(readlink -f "/proc/$pid/exe"); echo "$j"; grep '^JAVA_VERSION=' "$(dirname "$(dirname "$j")")/release"; tr '\0' '\n' < "/proc/$pid/cmdline" | grep -E '^-D(jdk.tls.(client|server).protocols|druid.client.https.protocol|druid.server.https.(includeProtocols|excludeProtocols|requireClientCertificate))='
```

Read only the relevant settings.

```bash
tr '\0:' '\n' < "/proc/$pid/cmdline" | grep -E '/(_common|broker|historical)/?$' | while IFS= read -r dir; do for f in "$dir"/{common.runtime,runtime}.properties; do if [ -r "$f" ]; then echo "$f"; grep -E '^[[:space:]]*druid\.(client\.https\.protocol|server\.https\.(includeProtocols|excludeProtocols|requireClientCertificate|requestClientCertificate)|broker\.http\.numMaxThreads|server\.http\.numThreads)[[:space:]]*=' "$f"; fi; done; done
```

## 2. Stay on Historical 7 (.98)

Look for server-side errors during the second stall, 31 December 2026 at 16:52:35–45 IST. The command checks both IST and UTC log formats.

```bash
for f in /media/production-setup/apache-druid-34.0.0/log/historical{.log,.out,.20261231.log,.20261231.log.gz}; do [ -f "$f" ] || continue; echo "$f"; zgrep -E '2026-12-31[T ](16:52|11:22):[345][0-9]' "$f" | grep -Ei 'SSL|handshake|TLS|Jetty|RejectedExecution|OutOfMemory|pause|reset by peer|broken pipe|42578' | cut -c 1-280 | head -n 20; done
```

**Stop here.** Put the two labeled outputs and matching log lines in sms. If only filenames appear, say “no matching errors”. Redact sensitive details. No log entry does not rule out a stalled handshake. Keep protocol, certificates and timeouts unchanged until we have evidence for a controlled test.
