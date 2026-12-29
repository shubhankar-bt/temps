#!/bin/sh
. /scripts/common.sh

umask 077
cd /data
[ "$HOSTNAME" = fc-ha-0 ] && [ ! -e seeded ] && [ ! -e release ] && [ ! -e appendonlydir ] || exit 1
case "$1" in
  empty) [ "$REGION" = DEV ] && [ ! -e dump.rdb ] || exit 1;;
  restore) [ -s dump.rdb ] && redis-check-rdb dump.rdb || exit 1;;
  *) exit 1;;
esac
# An authenticated loopback-only process loads the RDB before enabling AOF.
# Keep the password out of command lines. This port is never exposed by a Service.
printf 'requirepass %s\n' "$PASS" > /tmp/seed.conf
redis_module_config >> /tmp/seed.conf || { rm -f /tmp/seed.conf; exit 1; }
redis-server /tmp/seed.conf --port 16379 --bind 127.0.0.1 --dir /data --appendonly no --save "" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" || true; rm -f /tmp/seed.conf' EXIT
cli() { timeout 6 redis-cli -h 127.0.0.1 -p 16379 "$@"; }
for i in $(seq 1 60); do
  kill -0 "$pid" || exit 1
  if [ "$(cli ping 2>/dev/null)" = PONG ]; then break; fi
  sleep 1
done
kill -0 "$pid"
cli info server | grep -q "^process_id:$pid" || exit 1
[ "$(cli config set appendonly yes)" = OK ]
for i in $(seq 1 120); do
  if cli info persistence | grep -q '^aof_rewrite_in_progress:0' && cli info persistence | grep -q '^aof_last_bgrewrite_status:ok' && [ -s appendonlydir/appendonly.aof.manifest ]; then
    cli info keyspace
    cli shutdown nosave
    wait "$pid"
    trap - EXIT
    rm -f /tmp/seed.conf
    echo "$1" > seeded
    echo 'Seed ready'
    exit 0
  fi
  sleep 1
done
exit 1
