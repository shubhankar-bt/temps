#!/bin/sh
. /scripts/common.sh
host() { echo "fc-ha-$1.fc-ha.$POD_NAMESPACE.svc.cluster.local"; }
fail() { echo "$*" >&2; exit 1; }
health() {
  primary=''
  for i in 0 1 2; do
    h=$(host "$i")
    cli "$h" 26379 sentinel ckquorum fincore | grep -q '^OK' || fail "No quorum at $h"
    m=$(cli "$h" 26379 sentinel master fincore)
    echo "$m" | grep -A1 '^num-other-sentinels$' | grep -qx 2 || fail "Sentinel discovery incomplete at $h"
    echo "$m" | grep -A1 '^num-slaves$' | grep -qx 2 || fail "Wait for both replicas to be discovered at $h"
    echo "$m" | grep -A1 '^flags$' | grep -qx master || fail "Election or fault at $h"
    p=$(cli "$h" 26379 sentinel get-master-addr-by-name fincore | head -n 1)
    case "$p" in fc-ha-[012].fc-ha.$POD_NAMESPACE.svc.cluster.local) ;; *) fail "Invalid discovery at $h";; esac
    [ -z "$primary" ] || [ "$primary" = "$p" ] || fail 'Sentinels disagree'
    primary=$p
    [ "$(REDISCLI_AUTH="$APP" cli "$h" 26379 --user fincore sentinel get-master-addr-by-name fincore | head -n 1)" = "$p" ] || fail "Application discovery failed at $h"
  done
  for i in 0 1 2; do
    h=$(host "$i")
    r=$(cli "$h" 6379 info replication)
    echo "$r" | grep -E '^(role:|master_host:|master_link_status:|connected_slaves:|master_repl_offset:|slave_repl_offset:|slave[01]:)'
    if [ "$h" = "$primary" ]; then
      for slot in 0 1; do
        echo "$r" | grep -q "^slave$slot:.*state=online," || fail "Replica $slot is not online"
      done
      for check in role:master connected_slaves:2 min_slaves_good_slaves:2; do
        echo "$r" | grep -q "^$check" || fail "Primary check $check failed at $h"
      done
    else
      for check in role:slave master_host:$primary master_link_status:up master_sync_in_progress:0; do
        echo "$r" | grep -Fq "$check" || fail "Replica check $check failed at $h"
      done
    fi
    a=$(cli "$h" 6379 info persistence)
    for check in loading:0 aof_enabled:1 aof_last_write_status:ok aof_last_bgrewrite_status:ok; do
      echo "$a" | grep -q "^$check" || fail "Persistence check $check failed at $h"
    done
    [ "$(REDISCLI_AUTH="$APP" cli "$h" 6379 --user fincore ping)" = PONG ] || fail 'Application login failed'
  done
  echo "Primary $primary"
  cli "$primary" 6379 info keyspace
}
case "$1" in
  verify)
    for c in redis-server redis-cli redis-check-rdb timeout head grep seq sleep mv touch cat rm; do command -v "$c" || exit 1; done
    redis_module_config >/dev/null
    test -w /data && test -w /tmp || exit 1
    [ ! -e release ] || fail 'Already initialized'
    echo "$me verified"
    ;;
  release) echo "$REGION" > release.tmp; mv release.tmp release;;
  status) health;;
  switch)
    [ "$REGION" = DEV ] && [ "$(cat seeded)" = empty ] || fail "Requires isolated DEV demo"
    health
    old=$primary
    key="fincore:test:$(cat /proc/sys/kernel/random/uuid)"
    [ "$(REDISCLI_AUTH="$APP" cli "$old" 6379 --user fincore set "$key" alive EX 300 NX)" = OK ] || fail 'Canary write failed'
    sleep 2
    for i in 0 1 2; do [ "$(cli "$(host "$i")" 6379 get "$key")" = alive ] || fail 'Missing replica canary'; done
    [ "$(cli "$me" 26379 sentinel failover fincore)" = OK ] || fail 'Promotion refused'
    for t in $(seq 1 60); do
      sleep 2
      p=$(cli "$me" 26379 sentinel get-master-addr-by-name fincore | head -n 1)
      if [ "$p" != "$old" ] && (health) >/dev/null 2>&1; then
        health
        [ "$primary" != "$old" ] || exit 1
        [ "$(cli "$primary" 6379 get "$key")" = alive ] && [ "$(cli "$primary" 6379 ttl "$key")" -gt 0 ] || fail 'Lost canary or TTL'
        echo "Verified promotion from $old to $primary with expiring test key"
        exit 0
      fi
    done
    fail 'Switch did not settle. Inspect all roles before retrying.';;
  *) exit 1;;
esac
