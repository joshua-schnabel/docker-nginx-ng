#!/usr/bin/env bash
#
# Tests the image in all three TLS modes, with the restrictions of
# docker-compose.example.yml. ACME runs against a local Pebble server.
#
# Usage: [IMAGE=<ref>] [SKIP_BUILD=1] scripts/integration-test.sh

set -euo pipefail
cd "$(dirname "$0")/.."
# Git Bash would otherwise rewrite the container paths below
export MSYS_NO_PATHCONV=1
export IMAGE="${IMAGE:-nginx-integration}"

compose() { docker compose -p nginx-integration -f docker-compose.integration.yml "$@"; }
in_() { local service=$1; shift; compose exec -T "$service" "$@"; }
ok() { echo "ok   $*"; }
fail() { echo "FAIL $*" >&2; exit 1; }
# until_ok <seconds> <description> <command...>
until_ok() {
  local end=$((SECONDS + $1)) what=$2; shift 2
  until "$@" >/dev/null 2>&1; do
    [ "$SECONDS" -lt "$end" ] || fail "$what"
    sleep 1
  done
  ok "$what"
}
finish() {
  local status=$?
  if [ "$status" -ne 0 ]; then compose logs --tail 60 || true; fi
  compose down -v --remove-orphans >/dev/null 2>&1 || true
  exit "$status"
}
trap finish EXIT

[ -n "${SKIP_BUILD:-}" ] || docker build -t "$IMAGE" .
compose down -v --remove-orphans >/dev/null 2>&1 || true
compose up -d --no-build off custom acme

echo "== TLS_MODE=off"
until_ok 60 "health endpoint answers" in_ off curl -fs http://127.0.0.1:4444/health
in_ off curl -fs http://127.0.0.1:8080/ | grep "Welcome to your website" >/dev/null || fail "welcome page"
ok "welcome page"
in_ off nginx -t 2>/dev/null || fail "nginx -t"
ok "configuration is valid"
# Each worker publishes its counters once a second
counts_requests() { in_ off curl -fs http://127.0.0.1:4444/metrics | grep '^nginx_http_requests_total'; }
until_ok 10 "metrics" counts_requests
[ "$(in_ off id -u)" = 1001 ] || fail "runs as UID 1001"
ok "runs as UID 1001"

htpasswd=/application/data/passwords/htpasswd
in_ off /application/config/scripts/addUser.sh -u alice -p 's3cret pass' $htpasswd || fail "addUser.sh"
if in_ off /application/config/scripts/addUser.sh -u ../x -p x $htpasswd 2>/dev/null; then fail "addUser.sh takes a path as name"; fi
in_ off sh -c 'cat > /application/data/locations/private.conf <<CONF
location /private { include /application/config/snippets/basic_auth.conf; return 200 "in"; }
location /dav/ { include /application/config/snippets/basic_auth.conf; alias /application/data/webdav/; }
CONF
echo hello > /application/data/webdav/alice/f.txt; nginx -s reload'
until_ok 10 "basic auth accepts the user" in_ off curl -fs -u 'alice:s3cret pass' http://127.0.0.1:8080/dav/alice/f.txt
[ "$(in_ off curl -s -o /dev/null -w '%{http_code}' -u alice:wrong http://127.0.0.1:8080/dav/alice/f.txt)" = 401 ] || fail "basic auth rejects a wrong password"
ok "basic auth rejects a wrong password"

# As if the last rotation was long ago; the maintenance loop has to do the rest
in_ off sh -c 'printf "logrotate state -- version 2\n\"/application/data/logs/access.log\" 2020-1-1-0:0:0\n" > /application/data/logs/.logrotate.status'
until_ok 20 "the running container rotates logs" in_ off test -f /application/data/logs/access.log.1
in_ off curl -fs http://127.0.0.1:8080/ >/dev/null
until_ok 5 "nginx writes to the new log" in_ off test -s /application/data/logs/access.log

echo "== TLS_MODE=custom"
until_ok 90 "health endpoint answers" in_ custom curl -fs http://127.0.0.1:4444/health
in_ custom sh -c 'cd /application/data && sha256sum -c certs/before.sha256' >/dev/null || fail "the operator's certificate was changed"
ok "an expiring certificate of the operator's own is kept"
in_ custom curl -fsk https://127.0.0.1:8443/ | grep "Welcome to your website" >/dev/null || fail "HTTPS"
ok "HTTPS"
[ "$(in_ custom curl -sk -o /dev/null -w '%{http_version}' https://127.0.0.1:8443/)" = 2 ] || fail "HTTP/2"
ok "HTTP/2"
[ "$(in_ custom curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/)" = 301 ] || fail "FORCE_TLS redirects"
ok "FORCE_TLS redirects"

echo "== TLS_MODE=acme"
cert=/application/data/certs/www.example.test_example.test
served() { in_ acme sh -c "echo | openssl s_client -connect 127.0.0.1:8443 -servername www.example.test -showcerts 2>/dev/null"; }
served_by_pebble() { served | grep 'issuer=.*Pebble' >/dev/null; }
until_ok 120 "a certificate is issued and served" served_by_pebble
[ "$(served | grep -c 'BEGIN CERTIFICATE')" -ge 2 ] || fail "the intermediate certificate is served"
ok "the intermediate certificate is served"
in_ acme sh -c "openssl x509 -noout -ext subjectAltName -in $cert.pem" | grep 'www.example.test' | grep 'DNS:example.test' >/dev/null || fail "both names"
ok "the certificate covers both names"
[ "$(in_ acme stat -c %a $cert.key)" = 600 ] || fail "key permissions"
ok "key permissions"

# The state a volume of 1.3 is in
in_ acme sh -c "openssl x509 -in $cert.fullchain.pem -out $cert.pem; nginx -s reload"
serves_chain() { [ "$(served | grep -c 'BEGIN CERTIFICATE')" -ge 2 ]; }
until_ok 30 "a certificate without its chain is completed" serves_chain

started=$(docker inspect -f '{{.State.StartedAt}}' "$(compose ps -q acme)")
in_ acme sh -c "openssl req -x509 -newkey rsa:2048 -nodes -days 5 -subj /CN=www.example.test -keyout $cert.key -out $cert.pem 2>/dev/null; nginx -s reload"
until_ok 60 "the running container replaces it when it has to" served_by_pebble
[ "$(docker inspect -f '{{.State.StartedAt}}' "$(compose ps -q acme)")" = "$started" ] || fail "restarted meanwhile"

echo "== Stopping"
for service in off acme; do
  id=$(compose ps -q $service)
  docker stop -t 10 "$id" >/dev/null
  code=$(docker inspect -f '{{.State.ExitCode}}' "$id")
  [ "$code" = 0 ] || fail "$service stops with exit code $code"
  ok "$service stops cleanly"
done

echo "All tests passed."
