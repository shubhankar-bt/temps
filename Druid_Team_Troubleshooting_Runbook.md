# Step-by-Step Troubleshooting Guide for Druid Team
**Issue:** Intermittent `400 Object 'PRODUCT_WISE' not found` and ~10-second hangs on `/druid/v2/sql` (resulting in `502` errors in `AnalyticsService`).

---

## Step 1: Get the List of All Production Broker Hosts & Ports (No CLI Needed)

Before running any commands, find the exact hostname and port of every Druid Broker in production:

1. Open the **Apache Druid Web Console** in your browser.
2. Go to the **Services** tab in the top navigation bar.
3. Filter by **Type = `broker`** (you should see nodes like `fcproddruidbroker1`, `fcproddruidbroker2`, `fcproddruidbroker3`, `fcproddruidbroker4`, etc.).
4. Note down the **Host** and **TLS Port** (usually `8282`, or Plaintext Port `8082` if HTTPS is not enabled on internal broker ports) for **each** broker.

*(Alternative: Open the **Query** tab in the Druid Web Console and run:)*
```sql
SELECT host, server_type, plaintext_port, tls_port
FROM sys.servers
WHERE server_type = 'broker'
```

Also, while in the Web Console, quickly check the **Datasources** tab:
* Confirm **`PRODUCT_WISE`** shows **100% fully available** (green) and is not stuck loading/reloading segments.

---

## Step 2: Where to Run the `curl` Diagnostic Command

Pick **any ONE** of the 3 options below—whichever the Druid team normally uses:

### Option A: From Any Linux Server in the Druid Cluster (Recommended / Fastest)
1. **SSH into the Druid Router server** (or any Broker server, or your Linux jump/bastion server that can reach the Druid cluster).
2. Open the terminal and run the bash loop below.
3. Replace `<DRUID_USERNAME>`, `<DRUID_PASSWORD>`, `<BROKER_PORT>`, and the broker hostnames with your actual Prod values from Step 1:

```bash
USER="<DRUID_USERNAME>"
PASS="<DRUID_PASSWORD>"
PORT="8282"  # Use 8282 for HTTPS (or 8082 with http:// if plaintext)

for BROKER in fcproddruidbroker1 fcproddruidbroker2 fcproddruidbroker3 fcproddruidbroker4; do
  echo "========================================="
  echo "Testing Broker: $BROKER"
  curl -sk --max-time 15 -w "\nHTTP_STATUS:%{http_code} | TIME:%{time_total}s\n" \
    -u "$USER:$PASS" \
    -H "Content-Type: application/json" \
    -X POST "https://${BROKER}:${PORT}/druid/v2/sql" \
    -d '{"query": "SELECT TABLE_NAME FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = '\''PRODUCT_WISE'\''"}'
  echo ""
done
```

### Option B: If Druid Runs on Kubernetes / OpenShift
Run the exact same command from inside the Router pod or any debug pod in the Druid namespace:
```bash
kubectl exec -it <druid-router-pod-name> -n <druid-namespace> -- /bin/sh
```
Then paste and run the `for BROKER in ...` loop from Option A (using the Broker pod IPs or headless service DNS names).

### Option C: Using Postman (If You Don't Want to Use a Terminal)
If you have network/VPN access to the Broker nodes from your laptop:
1. Open **Postman** and create a **POST** request.
2. URL: `https://<BROKER_HOST>:<BROKER_PORT>/druid/v2/sql` (test each broker hostname one by one).
3. **Authorization tab:** Type = **Basic Auth**, enter the same `DRUID_USERNAME` and `DRUID_PASSWORD` used by `AnalyticsService`.
4. **Headers tab:** `Content-Type: application/json`.
5. **Body tab (raw -> JSON):**
   ```json
   {
     "query": "SELECT TABLE_NAME FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = 'PRODUCT_WISE'"
   }
   ```
6. Click **Send** for each broker and note the response and response time.

---

## Step 3: How to Read the Results & Fix the Issue

Compare the output across all Brokers:

| What You See on a Broker | What It Means | How to Fix It |
| :--- | :--- | :--- |
| **`[{"TABLE_NAME":"PRODUCT_WISE"}]`**<br>`HTTP_STATUS: 200` in **< 1 second** | **Healthy Broker.** | No action needed on this node. |
| **`[]` (Empty array)**<br>`HTTP_STATUS: 200` | **Broken / Out-of-Sync Broker.** This broker either lost segment metadata sync or has stale user RBAC permissions for `PRODUCT_WISE`. | 1. Check `broker.log` on this node for ZooKeeper/Coordinator errors or `basic-security` sync errors.<br>2. **Restart this Broker service** (it will reload fresh segment & security metadata on startup). |
| **Takes 10+ seconds or times out** | **Unhealthy / Overloaded Broker.** Likely stuck in Full GC, low heap memory, or lost connection to Historicals/ZooKeeper. | 1. Check JVM heap/GC logs and `broker.log` on this node.<br>2. **Restart this Broker service** to clear the stuck state. |
| **`HTTP_STATUS: 401` or `403`** | **Auth Config Mismatch.** This broker does not have the same Basic Auth user/role synced as the other brokers. | 1. Verify the `DRUID_USERNAME` user exists and has `READ` permission on `PRODUCT_WISE` in Druid security.<br>2. Resync security metadata or restart this Broker. |
| **Connection Refused / Host Unreachable** | **Dead Broker still registered in Load Balancer / Router.** | Remove the dead node from the Load Balancer / Router target pool or start the Broker process. |

---

## Step 4: Additional Check If ALL Brokers Return `PRODUCT_WISE` Normally

If every single Broker in Step 2 returns `[{"TABLE_NAME":"PRODUCT_WISE"}]` cleanly in `< 1s`, check these two things next:

1. **Check the Load Balancer / Router Pool (`druid.router.url`):**
   * Verify what exact backend hosts/IPs are configured behind the URL that `AnalyticsService` calls (`DRUID_URL`).
   * Make sure no extra/decommissioned/UAT Broker node (where the table might be named `PRODUCT_WISE_11_MAY` instead of `PRODUCT_WISE`) is sitting in that load balancer pool.
2. **Check Ingestion / Compaction Schedule on `PRODUCT_WISE`:**
   * In the Druid Web Console -> **Tasks** tab, check if any batch ingestion, overwrite, or compaction task was running on `PRODUCT_WISE` around the timestamps of the errors (`16:12 IST` and `16:18 IST`).
   * If a job drops segments before loading replacement segments, `PRODUCT_WISE` briefly disappears from SQL queries. Use atomic overwrite / append-and-replace ingestion instead of dropping segments first.

---

## Step 5: Verify the Fix

1. Re-run the Step 2 loop across **all** Brokers.
2. Confirm **every** Broker returns `[{"TABLE_NAME":"PRODUCT_WISE"}]` with `HTTP_STATUS: 200` in under 1 second.
3. Also test against the main **Router / Load Balancer URL** (`DRUID_URL`) 10 times in a row to confirm every round-robin request succeeds:
   ```bash
   for i in $(seq 1 10); do
     echo -n "Call $i: "
     curl -sk --max-time 15 -w " | HTTP:%{http_code} | TIME:%{time_total}s\n" \
       -u "<DRUID_USERNAME>:<DRUID_PASSWORD>" \
       -H "Content-Type: application/json" \
       -X POST "<DRUID_URL>/druid/v2/sql" \
       -d '{"query": "SELECT TABLE_NAME FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = '\''PRODUCT_WISE'\''"}'
   done
   ```
   All 10 calls must return `[{"TABLE_NAME":"PRODUCT_WISE"}]` with `HTTP:200` and no 10-second hangs.