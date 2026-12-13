#!/bin/bash
# Disposable clean Docker host only. Never run on production.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
for f in deploy.sh scripts/set-admin-password.sh scripts/configure-web-port.sh; do bash -n "$f"; done
sh -n scripts/check-db.sh
# Verify each old root name resolves to the same tracked content.
for pair in 'initdb.sql:db/initdb.sql' 'set-admin-password.sh:scripts/set-admin-password.sh' 'check-db.sh:scripts/check-db.sh' 'configure-web-port.sh:scripts/configure-web-port.sh'; do
  old=${pair%%:*}; new=${pair#*:}
  test -L "$old"
  test "$(readlink "$old")" = "$new"
  test -f "$new"
  cmp -s "$old" "$new"
done
[[ ! -e docker-compose.yml && ! -L docker-compose.yml && ! -e .env && ! -L .env ]]
if docker ps -a --format '{{.Names}}' | grep -Ex 'guacd|guacamole|guacamole-db'; then
  echo "Refusing to run against an existing Guacamole container." >&2; exit 1
fi
export COMPOSE_PROJECT_NAME=guac-regression-test-${BASHPID}
export COMPOSE_DISABLE_ENV_FILE=1
umask 077
cp docker-compose.example.yml docker-compose.yml
# This is a disposable test configuration; do not use these credentials in production.
sed -i 's/POSTGRES_PASSWORD: &db-password ""/POSTGRES_PASSWORD: \&db-password "test-db-password-unique-2026"/;s/127.0.0.1:3000:3000/127.0.0.1:18082:3000/' docker-compose.yml
cleanup() {
  local rc=$?
  if (( rc != 0 )); then docker compose logs --no-color postgres guacamole || true; fi
  docker compose down -v --remove-orphans || true
  rm -f docker-compose.yml
}
trap cleanup EXIT
docker compose config --quiet
docker compose up -d postgres
# Missing initial admin password must not result in a healthy DB after restart.
for i in $(seq 1 60); do
  if docker compose exec -T postgres pg_isready -h 127.0.0.1 -U guacamole_user -d guacamole_db >/dev/null 2>&1; then break; fi
  sleep 2
done
docker compose exec -T postgres pg_isready -h 127.0.0.1 -U guacamole_user -d guacamole_db
if docker compose exec -T postgres sh /usr/local/bin/guac-check-db.sh; then
  echo "ERROR: incomplete initialization reported healthy" >&2; exit 1
fi
test "$(docker compose exec -T postgres psql -U guacamole_user -d guacamole_db -Atc 'SELECT count(*) FROM guacamole_user')" = 0
docker compose down -v
rm docker-compose.yml

# Exercise the actual installer with special characters, without relying on .env.
export GUAC_ADMIN_USERNAME=test_admin
export GUAC_ADMIN_PASSWORD='test-${UNDEFINED} "quote" \slash #colon:'
export GUAC_BIND_ADDRESS=127.0.0.1 GUAC_PORT=18082
bash deploy.sh --generate-only
test "$(stat -c %a docker-compose.yml)" = 600
git check-ignore -q docker-compose.yml
[[ ! -e .env ]]
# Verify real resolved credentials inside the containers rather than relying on
# docker compose config serialization, which can re-escape dollar characters.
before=$(sha256sum docker-compose.yml)
bash deploy.sh --generate-only
test "$(sha256sum docker-compose.yml)" = "$before"
docker compose up -d --wait --wait-timeout 180
test "$(docker compose port guacamole 3000)" = '127.0.0.1:18082'
test "$(docker compose exec -T postgres printenv GUAC_ADMIN_PASSWORD)" = "$GUAC_ADMIN_PASSWORD"
dbpass=$(docker compose exec -T postgres printenv POSTGRES_PASSWORD)
[[ "$dbpass" =~ ^[a-f0-9]{64}$ ]]
test "$dbpass" = "$(docker compose exec -T guacamole printenv POSTGRESQL_PASSWORD)"
[[ "$dbpass" != "$GUAC_ADMIN_PASSWORD" ]]

login() {
  for i in $(seq 1 60); do
    if curl -fsS --data-urlencode "username=$GUAC_ADMIN_USERNAME" --data-urlencode "password=$GUAC_ADMIN_PASSWORD" http://127.0.0.1:18082/api/tokens >/dev/null 2>&1; then return 0; fi
    sleep 2
  done
  echo "Login failed" >&2; return 1
}
login
if curl -fsS -d 'username=guacadmin&password=guacadmin' http://127.0.0.1:18082/api/tokens >/dev/null 2>&1; then
  echo "ERROR: default account authenticated" >&2; exit 1
fi
if docker compose exec -T -e POSTGRES_PASSWORD=invalid-password postgres sh /usr/local/bin/guac-check-db.sh; then
  echo "ERROR: healthcheck accepted incorrect DB password" >&2; exit 1
fi
docker compose down
# Clear initial password after setup, then recreate using persisted YAML only.
sed -i 's/^      GUAC_ADMIN_PASSWORD: .*/      GUAC_ADMIN_PASSWORD: ""/' docker-compose.yml
docker compose up -d --wait --wait-timeout 180
test "$dbpass" = "$(docker compose exec -T postgres printenv POSTGRES_PASSWORD)"
login
# Exercise existing generated Compose files using the old root bind sources.
# Keep the existing database volume and credentials during recreation.
docker compose down
sed -i 's|\./db/initdb.sql:|./initdb.sql:|;s|\./scripts/set-admin-password.sh:|./set-admin-password.sh:|;s|\./scripts/check-db.sh:|./check-db.sh:|;s|\./scripts/configure-web-port.sh:|./configure-web-port.sh:|' docker-compose.yml
docker compose config --quiet
docker compose up -d --wait --wait-timeout 180
test "$dbpass" = "$(docker compose exec -T postgres printenv POSTGRES_PASSWORD)"
test "$(docker compose port guacamole 3000)" = '127.0.0.1:18082'
login
# The init scripts are not executed on existing volumes, so verify their
# mounted bytes explicitly in addition to the healthcheck and live login.
test "$(sha256sum db/initdb.sql | cut -d' ' -f1)" = "$(docker compose exec -T postgres sha256sum /docker-entrypoint-initdb.d/01-initdb.sql | cut -d' ' -f1)"
test "$(sha256sum scripts/set-admin-password.sh | cut -d' ' -f1)" = "$(docker compose exec -T postgres sha256sum /docker-entrypoint-initdb.d/99-set-admin-password.sh | cut -d' ' -f1)"
echo "Installer, escaping, failed initialization, authentication, persistence and legacy bind paths passed."
