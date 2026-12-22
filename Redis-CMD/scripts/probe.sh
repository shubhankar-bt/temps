#!/bin/sh
. /scripts/common.sh
[ -e release ] || exit 1
if [ "$1" = sentinel ]; then
  [ "$(cli "$me" 26379 ping)" = PONG ]
else
  r=$(cli "$me" 6379 info replication)
  echo "$r" | grep -Eq '^(role:master|master_link_status:up)' || exit 1
  echo "$r" | grep -q '^master_sync_in_progress:1' && exit 1
  cli "$me" 6379 info persistence | grep -q '^aof_last_write_status:ok'
fi
