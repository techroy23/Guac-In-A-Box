#!/bin/bash
# Disposable clean Docker host only. Never run on production.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
for f in deploy.sh scripts/set-admin-password.sh scripts/configure-web-port.sh scripts/clear-admin-password.sh; do bash -n "$f"; done
sh -n scripts/check-db.sh
# Verify the organized layout has no legacy root files or links.
for old in initdb.sql set-admin-password.sh check-db.sh configure-web-port.sh; do
  [[ ! -e "$old" && ! -L "$old" ]]
done
for required in db/initdb.sql scripts/set-admin-password.sh scripts/check-db.sh scripts/configure-web-port.sh; do
  [[ -f "$required" && ! -L "$required" ]]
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
  rm -f docker-compose.yml .docker-compose.tmp.regression .docker-compose.tmp.message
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
export GUAC_ADMIN_PASSWORD='test-${UNDEFINED} "quote" \slash #colon: ./check-db.sh:'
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
# A real obsolete bind source must still fail in both mount syntaxes.
# Do not start containers with intentionally invalid configurations.
cp docker-compose.yml .docker-compose.tmp.regression
sed -i 's|\./scripts/check-db.sh:|./check-db.sh:|' docker-compose.yml
if bash deploy.sh --generate-only > .docker-compose.tmp.message 2>&1; then
  echo "ERROR: legacy short-form mount was accepted" >&2; exit 1
fi
grep -q "Legacy bind paths" .docker-compose.tmp.message
cp .docker-compose.tmp.regression docker-compose.yml
sed -i 's|^      - ./scripts/check-db.sh:/usr/local/bin/guac-check-db.sh:ro$|      - type: bind\n        source: ./check-db.sh\n        target: /usr/local/bin/guac-check-db.sh\n        read_only: true|' docker-compose.yml
if bash deploy.sh --generate-only > .docker-compose.tmp.message 2>&1; then
  echo "ERROR: legacy long-form mount was accepted" >&2; exit 1
fi
grep -q "Legacy bind paths" .docker-compose.tmp.message
mv .docker-compose.tmp.regression docker-compose.yml
rm -f .docker-compose.tmp.message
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
# Simulate an unavailable login API without waiting through all retries.
# This must not change the file, password environment or running database.
mock_dir=$(mktemp -d)
printf '#!/bin/sh\nexit 22\n' > "$mock_dir/curl"
printf '#!/bin/sh\nexit 0\n' > "$mock_dir/sleep"
chmod 700 "$mock_dir/curl" "$mock_dir/sleep"
failure_db_id=$(docker compose ps -q postgres)
if PATH="$mock_dir:$PATH" bash deploy.sh --clear-admin-password > .docker-compose.tmp.message 2>&1; then
  rm -rf -- "$mock_dir"
  echo "ERROR: cleanup succeeded without login" >&2; exit 1
fi
rm -rf -- "$mock_dir"
grep -q "Login could not be verified" .docker-compose.tmp.message
rm -f .docker-compose.tmp.message
test "$(sha256sum docker-compose.yml)" = "$before"
test "$failure_db_id" = "$(docker compose ps -q postgres)"
test "$(docker compose exec -T postgres printenv GUAC_ADMIN_PASSWORD)" = "$GUAC_ADMIN_PASSWORD"
# Explicit cleanup for an existing running generated configuration.
old_db_id=$(docker compose ps -q postgres)
old_web_id=$(docker compose ps -q guacamole)
bash deploy.sh --clear-admin-password
grep -Fxq '      GUAC_ADMIN_PASSWORD: ""' docker-compose.yml
test -z "$(docker compose exec -T postgres printenv GUAC_ADMIN_PASSWORD)"
test "$dbpass" = "$(docker compose exec -T postgres printenv POSTGRES_PASSWORD)"
test "$old_db_id" != "$(docker compose ps -q postgres)"
test "$old_web_id" = "$(docker compose ps -q guacamole)"
login
# Repeating cleanup must be a no-op, not another database restart.
clean_db_id=$(docker compose ps -q postgres)
bash deploy.sh --clear-admin-password
test "$clean_db_id" = "$(docker compose ps -q postgres)"
docker compose down
docker compose up -d --wait --wait-timeout 180
test "$dbpass" = "$(docker compose exec -T postgres printenv POSTGRES_PASSWORD)"
login
# The init scripts are not executed on existing volumes, so verify their
# mounted bytes explicitly in addition to the healthcheck and live login.
test "$(sha256sum db/initdb.sql | cut -d' ' -f1)" = "$(docker compose exec -T postgres sha256sum /docker-entrypoint-initdb.d/01-initdb.sql | cut -d' ' -f1)"
test "$(sha256sum scripts/set-admin-password.sh | cut -d' ' -f1)" = "$(docker compose exec -T postgres sha256sum /docker-entrypoint-initdb.d/99-set-admin-password.sh | cut -d' ' -f1)"
# Fresh full installation must perform cleanup itself.
docker compose down -v
rm docker-compose.yml
bash deploy.sh
grep -Fxq '      GUAC_ADMIN_PASSWORD: ""' docker-compose.yml
test -z "$(docker compose exec -T postgres printenv GUAC_ADMIN_PASSWORD)"
login
echo "Installer, automatic and explicit password cleanup, authentication and persistence passed."
