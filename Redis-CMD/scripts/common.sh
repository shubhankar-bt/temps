set -eu
umask 077
cd /data
me="$HOSTNAME.fc-ha.backend.svc.cluster.local"
first="fc-ha-0.fc-ha.backend.svc.cluster.local"
for value in "$PASS" "$APP"; do
  case "$value" in *[!a-f0-9]*|'') echo 'Expected lowercase hex credentials' >&2; exit 2;; esac
  [ "${#value}" -eq 64 ] || exit 2
done
[ "$PASS" != "$APP" ] || exit 2
export REDISCLI_AUTH="$PASS"
case "$REGION:$TLS" in DEV:off|DEV:on|UAT:on|PROD:on) ;; *) exit 2;; esac
cli() {
  host="$1"; port="$2"; shift 2
  if [ "$TLS" = on ]; then
    timeout 5 redis-cli --tls --cacert /cert/ca.crt --sni "$host" --raw -h "$host" -p "$port" "$@"
  else
    timeout 5 redis-cli --raw -h "$host" -p "$port" "$@"
  fi
}
transport() {
  if [ "$TLS" = on ]; then
    cat <<END
port 0
tls-port $1
tls-cert-file /cert/tls.crt
tls-key-file /cert/tls.key
tls-ca-cert-file /cert/ca.crt
tls-replication yes
tls-auth-clients no
END
  else
    echo "port $1"
  fi
}
