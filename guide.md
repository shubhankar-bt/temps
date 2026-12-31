# Next step | Check the receiving side of Broker 2 timeouts

All three SQL IDs show a 10-second TLS handshake timeout. Do not repeat SQL, change TLS or restart services. Keep affected reports paused. Do not shift all traffic to Broker 2.

## 1. Run this same box on Historical 9 (.100), then Historical 6 (.97)

These are candidate peers based on matching timestamps. The previous summary listed each address only once per query, so it cannot conclusively identify the failed peer. The command checks the host before reading logs.

```bash
case "$(hostname -s)" in fcproddruidhist9|fcproddruidhist6) hostname -s; for f in /media/production-setup/apache-druid-34.0.0/log/historical{.log,.out,.20261231.log,.20261231.log.gz}; do [ -f "$f" ] || continue; echo "$f"; zgrep -E '^2026-12-31T(18:04:[2345]|18:05:[012]|12:34:[2345]|12:35:[012])' "$f" | grep -Ei 'SSLHandshake|handshake|protocol_version|connection reset|broken pipe|RejectedExecution|OutOfMemory|Pause Full|jetty/threadPool/(queueSize|isLowOnThreads|idle)|43d95a80|faad4378|ae6549bb' | grep -v 'LoggingRequestLogger' | cut -c 1-300 | tail -n 30; done ;; *) echo "STOP: $(hostname -s) is not Historical 9 or 6" ;; esac
```

## 2. Correlate with the network team in parallel

Ask for existing connection records from Broker 2 (10.190.224.87) to the Historical tier (.97–.101) on TCP 8284, 31 Dec 2026, **12:34:20–12:35:30 UTC**. Compare both ends for retransmissions, resets and any available TLS handshake timing. Confirm which peer received data and whether its response reached the Broker. No packet payloads needed.

| Broker failure time IST | Query ID prefix | Candidate peer |
|---|---|---|
| 18:04:47 | 43d95a80 | .100 |
| 18:04:58 | faad4378 | .100 |
| 18:05:18 | ae6549bb | .97 |

Return the hostname and sanitized results for each node in sms. If only filenames appear, say so. An empty server log cannot rule out a handshake failure. No further Broker log filtering is needed.
