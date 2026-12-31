# Broker 1 | Verify one thread snapshot

On **fcproddruidbroker1**, use Bash during an approved diagnostic window. No restart or configuration change. The previous filter reported zero matches without confirming that a dump was produced.

## 1. During the next slow dashboard request

If the request is still pending after three seconds, paste this once. It finds the live PID itself. A thread dump may briefly pause the JVM. Do not retry if attach is denied.

```bash
p=$(systemctl show druid-broker.service -p MainPID --value); if [[ $(hostname -s) == fcproddruidbroker1 && $p =~ ^[1-9][0-9]*$ && -x /media/production-setup/java_home/bin/jcmd ]]; then date -u; echo "Broker PID=$p"; /media/production-setup/java_home/bin/jcmd "$p" Thread.print | awk 'BEGIN{RS="";FS="\n"} /Full thread dump/{header=1} /^"/{threads++; if(tolower($0)~/netty|sslengine|sslhandler|channelresourcefactory|sun[.]security[.]ssl|nio worker|nio client/){network++; if($0~/BLOCKED|SslHandler|SSLEngine|ChannelResourceFactory|NettyHttpClient|sun[.]security[.]ssl/ && ++selected<=6){for(i=1;i<=NF && i<=15;i++) print $i;print ""}}} END{print "Dump header:",header+0,"Threads:",threads+0,"Network:",network+0,"Selected:",selected+0}'; echo "jcmd exit=${PIPESTATUS[0]}"; date -u; else echo 'Check Broker host, PID or jcmd path'; fi
```

**Check the last lines.** If jcmd exit is nonzero, the dump header is 0, or Threads is 0, stop and report the summary and error. Do not send a full thread dump. If Threads is positive and Selected is 0, the filter found no matching active frames.

## 2. When that request finishes

```bash
grep 'QueryLifecycle.*Faulty channel in resource pool' /media/production-setup/apache-druid-34.0.0/log/broker.log | tail -n 2 | cut -c 1-400
```

Put the filtered output, request outcome and time in sms. Remove sensitive values. Snapshot times are UTC. Broker logs use IST, 5 hours 30 minutes ahead. If the last warning predates the request, mark it as an earlier failure.
