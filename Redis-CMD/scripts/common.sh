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
