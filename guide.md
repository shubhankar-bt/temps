# Next step | Compare two TLS settings on a test Broker

**Use an isolated UAT Broker only.** Keep production Broker 1 (.86) running unchanged. If you have no isolated Broker or TLS 1.2 is outside your approved policy, stop here and report which condition applies.

## 1. Establish a baseline before changing anything

Use the same Druid 34 / Java 17 build, TLS settings and a populated UAT datasource. Confirm in the test Broker log that your Console requests reach that Broker. Run one query at a time, up to five times, about 40 seconds apart to exercise new connections. Record successes, elapsed times and handshake errors. Use only a test dataset.

```sql
SELECT * FROM "PRODUCT_WISE" LIMIT 10
```

**If the 10-second handshake error does not recur, stop.** A healthy baseline cannot show whether a change fixes production.

## 2. Change one setting on the isolated Broker only

Save the current UAT configuration revision. In the UAT deployment's **Broker-specific** runtime.properties (cluster/query/broker), set this property once. Replace an existing Broker value if present. Leave the shared common file, JVM flags, server protocols, truststore, hostname verification and timeouts alone.

```properties
druid.client.https.protocol=TLSv1.2
```

Use the normal UAT rollout to restart only the isolated Broker. Verify discovery and datasource visibility. Verify the negotiated protocol on a fresh outbound connection using approved TLS telemetry. A configuration value alone cannot confirm what was negotiated. If the Broker cannot connect, roll back immediately.

## 3. Compare, then restore

Repeat the same query count and spacing through the same test Broker. Compare only runs that opened fresh connections. Restore the saved revision, restart the test Broker and confirm service health. If possible, repeat the original test after rollback to distinguish the setting from the effect of restarting.

Return only this summary in sms. Do not include result rows or secrets.

| Run | Negotiated TLS | Queries attempted | 10s handshake failures | Other failures | Times in ms |
|---|---|---:|---:|---:|---|
| Original | | | | | |
| Broker override | | | | | |
| Restored | | | | | |

If the override alone clears reproducible failures and they return after rollback, escalate as a potential TLS interoperability issue. If both fail, stop protocol changes. A short successful test is insufficient for production rollout.

[Druid internal TLS configuration](https://druid.apache.org/docs/latest/development/extensions-core/simple-client-sslcontext/)
