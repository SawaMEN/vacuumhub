#!/usr/bin/env bash
# Run only on an isolated disposable Linux CI VM with systemd as PID 1.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ $EUID == 0 && -d /run/systemd/system ]]
[[ ! -e /etc/vacuumhub && ! -e /opt/vacuumhub && ! -e /var/lib/vacuumhub ]]
BIN="$1"
TMP="$(mktemp -d)"
cleanup(){
 local rc=$?
 trap - EXIT
 if ((rc));then journalctl -u vacuumhub.service -n 60 --no-pager >&2 || true;fi
 systemctl disable --now vacuumhub.service vacuumhub-cert-renew.timer 2>/dev/null || true
 rm -f /etc/systemd/system/vacuumhub.service /etc/systemd/system/vacuumhub-cert-renew.{service,timer} /usr/local/bin/vacuumhub
 systemctl daemon-reload || true
 rm -rf /opt/vacuumhub /etc/vacuumhub /var/lib/vacuumhub /var/backups/vacuumhub "$TMP"
 exit "$rc"
}
trap cleanup EXIT
mkdir -p "$TMP/pkg/deploy" "$TMP/pkg/scripts"
install -m 0755 "$BIN" "$TMP/pkg/vacuumhub"
cp "$ROOT/install.sh" "$TMP/pkg/"
cp "$ROOT/deploy/vacuumhub" "$ROOT/deploy/vacuumhub.service" "$ROOT/deploy/vacuumhub-cert-renew.service" "$ROOT/deploy/vacuumhub-cert-renew.timer" "$TMP/pkg/deploy/"
cp "$ROOT/scripts/"{backup-native,restore-drill-native,restore-native}.sh "$TMP/pkg/scripts/"
tar -czf "$TMP/package.tar.gz" -C "$TMP/pkg" vacuumhub install.sh deploy scripts
export VACUUMHUB_NONINTERACTIVE=1 VACUUMHUB_MODE=domain VACUUMHUB_HOST=example.org
export VACUUMHUB_PORT=18443 VACUUMHUB_TLS_MODE=selfsigned VACUUMHUB_ADMIN_USER=testadmin
export VACUUMHUB_ADMIN_PASSWORD=' x:пароль! '
export VACUUMHUB_PACKAGE="$TMP/package.tar.gz"
export VACUUMHUB_PACKAGE_SHA256="$(sha256sum "$VACUUMHUB_PACKAGE" | awk '{print $1}')"
bash "$ROOT/install.sh" --install
systemctl is-active --quiet vacuumhub.service
req(){
 curl --noproxy '*' --cacert /etc/vacuumhub/tls/cert.pem --resolve example.org:18443:127.0.0.1 \
  --silent --show-error --max-time 8 "$@" https://example.org:18443/"$PATH_TO_CHECK"
}
PATH_TO_CHECK=api/v1/ready req --fail | grep -q ready
PATH_TO_CHECK=admin.html req -o /dev/null -w '%{http_code}' | grep -qx 401
PATH_TO_CHECK=admin.html req --fail --user "testadmin:$VACUUMHUB_ADMIN_PASSWORD" >/dev/null
PATH_TO_CHECK=api/v1/admin/models req --fail --user "testadmin:$VACUUMHUB_ADMIN_PASSWORD" \
 -H 'X-Vacuumhub-Request: same-origin' -H 'Content-Type: application/json' \
 --data '{"slug":"native-ci-persist","brand":"Roborock","name":"Native CI persistence"}' >/dev/null
bash /opt/vacuumhub/scripts/backup-native.sh "$TMP/backups"
archive="$(find "$TMP/backups" -name '*.tar.gz' -print -quit)"
bash /opt/vacuumhub/scripts/restore-drill-native.sh "$archive"
bash "$ROOT/install.sh" --update
PATH_TO_CHECK=api/v1/models req --fail | grep -q native-ci-persist
export VACUUMHUB_ADMIN_PASSWORD='z'
bash "$ROOT/install.sh" --credentials
PATH_TO_CHECK=admin.html req --fail --user testadmin:z >/dev/null
PATH_TO_CHECK=admin.html req --user 'testadmin:wrong' -o /dev/null -w '%{http_code}' | grep -qx 401
bash "$ROOT/install.sh" --uninstall
[[ -s /var/lib/vacuumhub/vacuumhub.sqlite && ! -e /opt/vacuumhub/vacuumhub ]]
echo 'Native systemd installation, readiness, authentication, backup, update and uninstall passed.'
