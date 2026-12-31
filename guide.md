# Broker 1 only | Retrieve the three failure causes

Stay on **fcproddruidbroker1**. No new query, socket monitoring or restart required. The last upload contains the warnings but omits the causes beneath them.

### 1. Paste this single line in Bash

```bash
awk '/^[0-9][0-9][0-9][0-9]-/ {keep=($0 ~ /QueryLifecycle/ && $0 ~ /2ec5a1b9-3a8a-4098-84dd-00d3a3f3352c|4d7e4593-fcf7-494f-beb6-8e111624d7a1|ef3598c4-46f0-4a48-b214-a16df6942714/); if(keep){n++;print substr($0,1,400)}} keep && /Caused by:/ {print substr($0,1,300)} END {print "Matched query warnings:",n+0}' /media/production-setup/apache-druid-34.0.0/log/broker.log
```

### 2. Check the last line

- **3 matches with causes** — put just the warnings and all matching **Caused by** lines in sms. Stop here.
- **Missing matches or no causes** — also run the box below. It checks the same time window in the current and dated logs. Lines are marked by file and line number. Nearby errors may belong to other requests.

```bash
awk 'FNR==1 {keep=0} /^[0-9][0-9][0-9][0-9]-/ {keep=($0 ~ /^2026-12-31T16:3[67]:/)} keep && /Caused by:|QueryLifecycle.*Faulty channel/ {print FILENAME,FNR,substr($0,1,400)}' /media/production-setup/apache-druid-34.0.0/log/broker{,.20261231}.log | tail -n 45
```

If the dated file is absent, report that along with any output. Redact secrets and business data. The key detail is the deepest cause under each warning at 16:36:39, 16:37:07 and 16:37:28 IST.
