# Drill-down outage | Broker 2 only

Keep affected reports paused. Both Brokers failed during the test. Do not move all traffic to .87, restart either Broker or change TLS. Notify the Druid and network incident owners now.

## Switch to fcproddruidbroker2 (10.190.224.87) first

The previous command ran on Broker 1. Use your approved SSH session for Broker 2. The command below checks the hostname before reading the log.

This reads existing logs for the three failed SQL IDs at 18:04:47, 18:04:58 and 18:05:18 IST. No frontend retry is necessary.

 
```bash
if [ "$(hostname -s)" = fcproddruidbroker2 ]; then echo "Checking Broker 2"; awk '/^[0-9][0-9][0-9][0-9]-/ {t=$1; id=""; if(match($0,/43d95a80-fb78-4cae-a8b9-ec7ddc790957|faad4378-e415-4b19-89f6-3b9f7a49e9b0|ae6549bb-d01e-4288-97ae-619a64361af0/)) id=substr($0,RSTART,RLENGTH)} id!="" && !/LoggingRequestLogger/ {s=$0; while(match(s,/10[.]190[.]224[.][0-9]+:8284|Handshake did not complete within [0-9]+ms|Failed to handshake|protocol_version|PKIX|Connection refused|Connection reset|ConnectTimeoutException|ReadTimeoutException/)){k=id " " substr(s,RSTART,RLENGTH); if(!seen[k]++){print t,k; n++} s=substr(s,RSTART+RLENGTH)}} END{print "Unique matches:",n+0}' /media/production-setup/apache-druid-34.0.0/log/broker.log; else echo "STOP: on $(hostname -s). Use fcproddruidbroker2 (10.190.224.87)."; fi
```

Return the short output in sms. The count is distinct ID and evidence pairs, not failed requests. A listed address alone does not prove that peer failed. If there are no matches, preserve the original logs for the incident team.

**Incident handoff:** Compare Broker 2 outbound and Historical inbound TLS events for 31 Dec 2026, 12:34:25–12:35:21 UTC. Check whether the server received the handshake and whether the response reached the Broker. Correlate the Analytics request IDs or timestamps before assigning attempts to a particular click. Broker 1 also returned four object lookup errors. A passing LIMIT query cannot establish drill-down recovery. Require correct totals for the same authorized drill-down through the application before reopening.
