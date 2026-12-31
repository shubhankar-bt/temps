# Druid | Start here on Broker 1

Stay on **fcproddruidbroker1 (10.190.224.86)** for steps 1–2. Copy one box at a time. These checks are read-only. No restart or certificate change.

## 1. Find the Broker’s actual error

Confirm the hostname. If it differs, switch to Broker 1 before continuing.

```bash
hostname -s
```

Read the two application logs directly. The first field gives the file and line number. Look for the peer address and the last cause in the same trace.

```bash
grep -HinE 'Faulty channel|Failed to handshake|Handshake did not complete|PKIX|SSLHandshakeException|certificate_unknown|Connection refused|Connection reset|No subject alternative|ConnectTimeoutException' /media/production-setup/apache-druid-34.0.0/log/broker.{log,out} | tail -n 30
```

If empty, report “no matches”. If a file is missing, report the filename. A **10000ms** timeout means the handshake stalled. A **PKIX** error points to certificate validation. Keep these separate.

## 2. Identify the Broker TLS configuration

This prints only selected settings from Broker and common configuration files. Several profiles may exist. Keep filenames and do not edit them.

```bash
find /media/production-setup/apache-druid-34.0.0/conf -type f \( -name common.runtime.properties -o -path '*/broker/runtime.properties' \) -exec grep -HE '^[[:space:]]*druid\.(client\.https\.(trustStorePath|trustStoreType|protocol)|broker\.http\.(connectTimeout|readTimeout|unusedConnectionTimeout|numConnections)|extensions\.loadList)[[:space:]]*=' {} +
```

Identify which configuration directories the running JVM references. If blank, report that result. Do not paste full JVM arguments or passwords.

```bash
tr '\0' '\n' < "/proc/$(systemctl show druid-broker.service -p MainPID --value)/cmdline" | tr ':' '\n' | grep -E '^([./]|conf/).*(/broker|/_common)/?$'
```

## 3. Switch to Druid Console → Query

Run this SQL once. It uses the columns your cluster actually exposes. The previous capacity query failed on current_size.

```sql
SELECT * FROM sys.servers WHERE UPPER("server_type") = 'HISTORICAL' ORDER BY "host"
```

Keep the column names and five rows. If capacity fields are absent, capture the Historical capacity values from Console → Services.

**Stop here.** Put the filtered output from steps 1–2 and the table from step 3 in sms. Remove tokens, credentials and business values. No need to repeat TCP tests or run Historical service commands on the Broker.
