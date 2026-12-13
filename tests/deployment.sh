#!/bin/bash
# Run on a clean disposable Docker host, NOT a production Guacamole host.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
for f in deploy.sh set-admin-password.sh; do bash -n "$f"; done
sh -n check-db.sh
if docker ps -a --format '{{.Names}}' | grep -Ex 'guacd|guacamole|guacamole-db'; then
  echo "Refusing to run against an existing Guacamole container." >&2
  exit 1
fi
export COMPOSE_PROJECT_NAME=guac-regression-test-${BASHPID}
export TOTP_ENABLED=false WEBAPP_CONTEXT=ROOT REMOTE_IP_VALVE_ENABLED=false
export GUAC_DATABASE=guacamole_db GUAC_USERNAME=guacamole_user
export GUAC_PASSWORD=test-db-password-unique-2026
export GUAC_ADMIN_USERNAME=test_admin GUAC_ADMIN_PASSWORD=
export GUAC_BIND_ADDRESS=127.0.0.1 GUAC_PORT=18082
trap 'docker compose down -v --remove-orphans' EXIT
docker compose config --quiet
docker compose up -d postgres
# Missing admin password must not yield a healthy database after restart.
for i in $(seq 1 60); do
  if docker compose exec -T postgres pg_isready -h 127.0.0.1 -U "$GUAC_USERNAME" -d "$GUAC_DATABASE" >/dev/null 2>&1; then break; fi
  sleep 2
done
docker compose exec -T postgres pg_isready -h 127.0.0.1 -U "$GUAC_USERNAME" -d "$GUAC_DATABASE"
if docker compose exec -T postgres sh /usr/local/bin/guac-check-db.sh; then
  echo "ERROR: incomplete initialization reported healthy" >&2; exit 1
fi
test "$(docker compose exec -T postgres psql -U "$GUAC_USERNAME" -d "$GUAC_DATABASE" -Atc 'SELECT count(*) FROM guacamole_user')" = 0
docker compose down -v
export GUAC_ADMIN_PASSWORD='test-admin-password-unique-2026'
docker compose up -d --wait --wait-timeout 180
# Actual API login, not just process status.
for i in $(seq 1 60); do
  if curl -fsS --data-urlencode "username=$GUAC_ADMIN_USERNAME" --data-urlencode "password=$GUAC_ADMIN_PASSWORD" http://127.0.0.1:18082/api/tokens >/dev/null 2>&1; then
    echo "Custom administrator authenticated."
    break
  fi
  if [ "$i" = 60 ]; then echo "Login failed" >&2; exit 1; fi
  sleep 2
done
if curl -fsS -d 'username=guacadmin&password=guacadmin' http://127.0.0.1:18082/api/tokens >/dev/null 2>&1; then
  echo "ERROR: default account authenticated" >&2; exit 1
fi
if docker compose exec -T -e POSTGRES_PASSWORD=invalid-password postgres sh /usr/local/bin/guac-check-db.sh; then
  echo "ERROR: healthcheck accepted incorrect DB password" >&2; exit 1
fi
docker compose down
export GUAC_ADMIN_PASSWORD=
docker compose up -d --wait --wait-timeout 180
for i in $(seq 1 60); do
  if curl -fsS --data-urlencode "username=$GUAC_ADMIN_USERNAME" --data-urlencode "password=test-admin-password-unique-2026" http://127.0.0.1:18082/api/tokens >/dev/null 2>&1; then
    echo "Existing volume restarted and original credentials still work."
    break
  fi
  if [ "$i" = 60 ]; then echo "Login after recreation failed" >&2; exit 1; fi
  sleep 2
done
