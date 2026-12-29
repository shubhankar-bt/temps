set -eu
umask 077
cd /data
me="$HOSTNAME.fc-ha.$POD_NAMESPACE.svc.cluster.local"
first="fc-ha-0.fc-ha.$POD_NAMESPACE.svc.cluster.local"
for value in "$PASS" "$APP"; do
  case "$value" in *[!a-f0-9]*|'') echo 'Expected lowercase hex credentials' >&2; exit 2;; esac
  [ "${#value}" -eq 64 ] || exit 2
done
[ "$PASS" != "$APP" ] || exit 2
export REDISCLI_AUTH="$PASS"
case "$REGION" in DEV|UAT|PROD) ;; *) exit 2;; esac
[ "$TLS" = off ] || exit 2
cli() {
  host="$1"; port="$2"; shift 2
  timeout 5 redis-cli --raw -h "$host" -p "$port" "$@"
}

# Redis Stack images use these same module arguments in their original launcher.
# Plain Redis images have no Stack library directory and require no modules.
redis_module_config() {
  lib=/opt/redis-stack/lib
  [ -d "$lib" ] || return 0
  for file in rediscompat.so redisearch.so redistimeseries.so rejson.so redisbloom.so redisgears.so libredisgears_v8_plugin.so; do
    [ -r "$lib/$file" ] || { echo "Missing Redis Stack library: $lib/$file" >&2; return 1; }
  done
  printf '%s\n' \
    "loadmodule $lib/rediscompat.so" \
    "loadmodule $lib/redisearch.so MAXSEARCHRESULTS 10000 MAXAGGREGATERESULTS 10000" \
    "loadmodule $lib/redistimeseries.so" \
    "loadmodule $lib/rejson.so" \
    "loadmodule $lib/redisbloom.so" \
    "loadmodule $lib/redisgears.so v8-plugin-path $lib/libredisgears_v8_plugin.so"
}
