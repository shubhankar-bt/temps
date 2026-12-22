#!/bin/sh
. /scripts/common.sh
unset REDISCLI_AUTH
umask 077
cd /data
[ "$HOSTNAME" = fc-ha-0 ] && [ ! -e release ] && [ ! -e appendonlydir ] || exit 1
case "$1" in
  empty) [ "$REGION" = DEV ] && [ ! -e dump.rdb ] || exit 1;;
  restore) [ "$TLS" = on ] && [ -s dump.rdb ] && redis-check-rdb dump.rdb || exit 1;;
  *) exit 1;;
esac
# Isolated Unix socket. Load RDB before enabling AOF.
redis-server --port 0 --unixsocket /tmp/seed.sock --dir /data --appendonly no --save "" --daemonize yes --pidfile /tmp/seed.pid
cli() { redis-cli -s /tmp/seed.sock "$@"; }
trap 'cli shutdown nosave || true' EXIT
for i in $(seq 1 60); do
  if [ "$(cli ping)" = PONG ]; then break; fi
  sleep 1
done
[ "$(cli config set appendonly yes)" = OK ]
for i in $(seq 1 120); do
  if cli info persistence | grep -q '^aof_rewrite_in_progress:0' && cli info persistence | grep -q '^aof_last_bgrewrite_status:ok' && [ -s appendonlydir/appendonly.aof.manifest ]; then
    cli info keyspace
    cli shutdown nosave
    trap - EXIT
    echo "$1" > seeded
    echo 'Seed ready'
    exit 0
  fi
  sleep 1
done
exit 1
