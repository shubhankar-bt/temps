#!/usr/bin/env bash
# Run with bash ha.sh DEV check from the downloaded folder.
set -euo pipefail
umask 077
cd -- "$(dirname -- "$0")"
die() { printf 'STOP: %s\n' "$*" >&2; exit 1; }
[[ $# == 2 ]] || die "Usage: bash ha.sh DEV check|install|pods|verify|demo|restore|start|status|switch"
region=$1
action=$2
case "$region" in DEV|UAT|PROD) ;; *) die 'Choose DEV, UAT or PROD';; esac
case "$action" in
  demo|switch) [[ $region == DEV ]] || die 'DEV only';;
  check|install|pods|verify|restore|start|status) ;;
  *) die "Unknown action";;
esac
command -v kubectl >/dev/null || die 'kubectl missing from PATH'
file="$HOME/.config/fc-ha/$region.env"
[[ -r $file ]] || die "Copy config/linux.env.example to $file and edit it first"
CFG= CTX= API= NSUID= KEYDIR= TLS= IMAGE= STORAGE=
while IFS= read -r line || [[ -n $line ]]; do
  line=${line%$'\r'}
  case "$line" in
    ''|'#'*) continue;;
    CFG=*|CTX=*|API=*|NSUID=*|KEYDIR=*|TLS=*|IMAGE=*|STORAGE=*)
      printf -v "${line%%=*}" '%s' "${line#*=}";;
    *) die 'Expected NAME=value in the private settings file';;
  esac
done < "$file"
[[ $CFG == /* && -r $CFG && -f $CFG && -n $CTX && $API == https://* && -n $NSUID ]] || die "Check CFG, CTX, API and NSUID in $file"
case "$region:$TLS" in DEV:off|DEV:on|UAT:on|PROD:on) ;; *) die 'Check TLS mode';; esac
if [[ $action == restore && $TLS != on ]]; then die 'Restore requires TLS=on'; fi
k() { kubectl --kubeconfig "$CFG" --context "$CTX" -n backend "$@"; }
server=$(k config view --minify -o 'jsonpath={.clusters[0].cluster.server}')
uid=$(k get namespace backend -o 'jsonpath={.metadata.uid}')
[[ $server == "$API" && $uid == "$NSUID" ]] || die 'Wrong API server or namespace UID'
echo "Verified $region $CTX $server backend $uid"
if [[ $action != check && $action != install ]]; then
  actual=$(k get configmap fc-ha-settings -o 'jsonpath={.data.REGION}:{.data.TLS}')
  [[ $actual == "$region:$TLS" ]] || die 'Installed region/TLS differs from local settings'
fi
manifest() {
  sed -e "s|replace-me.invalid/redis-server:replace-me|$IMAGE|g" \
      -e "s|replace-me-storage-class|$STORAGE|g" redis-ha.yaml
}
preflight() {
  [[ $IMAGE =~ ^[[:alnum:]_.:/-]+@sha256:[a-f0-9]{64}$ ]] || die 'Set IMAGE to an approved registry path pinned by digest'
  [[ $STORAGE =~ ^[a-z0-9][a-z0-9.-]*$ ]] || die 'Set STORAGE'
  [[ $(grep -Fc 'image: replace-me.invalid/redis-server:replace-me' redis-ha.yaml) == 2 ]] || die 'Use the unedited public redis-ha.yaml'
  grep -Fq 'storageClassName: replace-me-storage-class' redis-ha.yaml || die 'Use the original storage placeholder'
  for f in common start probe seed manage; do
    [[ -s scripts/$f.sh ]] || die "Missing scripts/$f.sh"
    if grep -q $'\r' "scripts/$f.sh"; then die "Convert scripts/$f.sh to LF"; fi
    sh -n "scripts/$f.sh"
  done
  k get nodes
  k get storageclass "$STORAGE"
  k get sa redis-sa
  k get svc,networkpolicy,pvc,resourcequota
  for obj in pvc/data-fc-ha-{0,1,2} configmap/fc-ha configmap/fc-ha-settings; do
    found=$(k get "$obj" --ignore-not-found -o name)
    [[ -z $found ]] || die "$obj exists. Do not overwrite an existing installation."
  done
  manifest | k create --dry-run=server -f -
  echo 'Dry run passed. Check scheduling, quotas and storage before installing.'
}
credentials() {
  [[ $KEYDIR == /* && -d $KEYDIR ]] || die 'Set KEYDIR to a private absolute directory'
  for f in admin.txt app.txt; do
    path=$KEYDIR/$f
    [[ -f $path && -r $path && $(wc -c < "$path") -eq 64 ]] && LC_ALL=C grep -Eq '^[a-f0-9]{64}$' "$path" || die "Invalid $f"
  done
  if cmp -s "$KEYDIR/admin.txt" "$KEYDIR/app.txt"; then die 'Use two different passwords'; fi
  if [[ $TLS == on ]]; then
    for f in ca.crt tls.crt tls.key; do [[ -s $KEYDIR/$f && -r $KEYDIR/$f ]] || die "Missing $f"; done
  fi
}
confirm() {
  read -r -p "Type $region-$action to confirm: " reply
  [[ $reply == "$region-$action" ]] || die 'Cancelled'
}
pods() {
  k get pods -l fincore-redis=ha-v1 -o wide
  k get pvc
  k get endpointslices -l kubernetes.io/service-name=redis-service -o wide
}
run() { local n=$1; shift; k exec "fc-ha-$n" -c redis -- "$@"; }
each() { for i in 0 1 2; do run "$i" sh /scripts/manage.sh "$1"; done; }
start() {
  run 0 sh -c 'test -f /data/seeded'
  each release
  k wait --for=condition=Ready pod/fc-ha-{0,1,2} --timeout=300s
  echo "Allow discovery to settle, then run bash ha.sh $region status"
}
case "$action" in
  check) preflight;;
  install)
    credentials
    preflight
    confirm
    k create configmap fc-ha-settings --from-literal=REGION="$region" --from-literal=TLS="$TLS"
    k create configmap fc-ha --from-file=scripts/{common,start,probe,seed,manage}.sh
    k create secret generic fc-ha-auth --from-file=password="$KEYDIR/admin.txt"
    k create secret generic fc-ha-app --from-file=password="$KEYDIR/app.txt"
    if [[ $TLS == on ]]; then
      k create secret generic fc-ha-tls --from-file=ca.crt="$KEYDIR/ca.crt" --from-file=tls.crt="$KEYDIR/tls.crt" --from-file=tls.key="$KEYDIR/tls.key"
    fi
    manifest | k create -f -
    pods;;
  pods) pods;;
  verify) each verify;;
  demo) each verify; confirm; run 0 sh /scripts/seed.sh empty; start;;
  restore) each verify; confirm; run 0 sh /scripts/seed.sh restore; echo 'Compare key counts before start.';;
  start) confirm; start;;
  status) run 0 sh /scripts/manage.sh status;;
  switch) confirm; run 0 sh /scripts/manage.sh switch;;
esac
