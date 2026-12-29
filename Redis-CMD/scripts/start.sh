#!/bin/sh
. /scripts/common.sh
while [ ! -f release ]; do sleep 2; done
[ "$(cat release)" = "$REGION" ] || exit 1
echo "user default on >$PASS ~* &* +@all" > /tmp/service.acl
if [ "$1" = sentinel ]; then
  echo "user fincore on >$APP -@all +auth +hello +ping +role +command +client|setname +client|getname +client|id +client|setinfo +sentinel|get-master-addr-by-name +sentinel|master +sentinel|masters +sentinel|replicas +sentinel|sentinels +sentinel|myid" >> /tmp/service.acl
  if [ ! -s sentinel.conf ]; then
    [ ! -e sentinel-created ] || exit 1
    echo "port 26379" > initial.conf
    cat >>initial.conf <<END
bind 0.0.0.0
dir /data
aclfile /tmp/service.acl
sentinel sentinel-user default
sentinel sentinel-pass $PASS
sentinel resolve-hostnames yes
sentinel announce-hostnames yes
sentinel announce-ip $me
sentinel announce-port 26379
sentinel monitor fincore $first 6379 2
sentinel auth-pass fincore $PASS
sentinel down-after-milliseconds fincore 15000
sentinel failover-timeout fincore 60000
sentinel parallel-syncs fincore 1
END
    mv initial.conf sentinel.conf
    touch sentinel-created
  fi
  exec redis-server /data/sentinel.conf --sentinel
fi
echo "user fincore on >$APP ~* resetchannels &fincore:* &notifications:push &notifications:progress &fincore_cache_evict_topic -@all +@read +@write +@transaction +@scripting +@pubsub -@dangerous +keys +ping +auth +hello +select +client|setname +client|getname +client|id +client|setinfo +role +info +command +wait" >> /tmp/service.acl
query() {
  cli "fc-ha-$1.fc-ha.$POD_NAMESPACE.svc.cluster.local" 26379 SENTINEL get-master-addr-by-name fincore 2>/dev/null | head -n 1
}
while :; do
  a=$(query 0); b=$(query 1); c=$(query 2)
  primary=''
  if [ "$a" = "$b" ] || [ "$a" = "$c" ]; then primary="$a"; elif [ "$b" = "$c" ]; then primary="$b"; fi
  case "$primary" in fc-ha-[012].fc-ha.$POD_NAMESPACE.svc.cluster.local) break;; esac
  sleep 2
done
echo "port 6379" > redis.conf
cat >>redis.conf <<END
bind 0.0.0.0
protected-mode yes
dir /data
aclfile /tmp/service.acl
masterauth $PASS
replica-announce-ip $me
replica-announce-port 6379
replica-read-only yes
min-replicas-to-write 1
min-replicas-max-lag 5
maxmemory 384mb
maxmemory-policy noeviction
repl-backlog-size 16mb
appendonly yes
appendfsync everysec
save 3600 1 300 100 60 10000
END
redis_module_config >> redis.conf
if [ "$primary" != "$me" ]; then
  echo "replicaof $primary 6379" >> redis.conf
elif [ ! -s appendonlydir/appendonly.aof.manifest ]; then
  echo 'Refusing to start a primary without persistent AOF' >&2
  exit 1
fi
exec redis-server /data/redis.conf
