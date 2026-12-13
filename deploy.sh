#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
fail() { printf 'ERROR: %s\n' "$1" >&2; exit 1; }
docker compose version >/dev/null

if [[ -e .env || -L .env ]]; then
  echo "Using existing .env; administrator settings only apply to an empty database."
  docker compose up -d --wait --wait-timeout 120
  echo "Containers started. Check the web UI using the settings in .env."
  exit 0
fi

# Do not generate new credentials for an existing volume from an older version.
existing=$(docker volume ls --filter label=com.docker.compose.volume=guacamole-db-data --format '{{.Name}}')
[[ -z "$existing" ]] || fail "Existing Guacamole volume detected. Recreate .env with ORIGINAL DB credentials and bind/port settings. Do not delete your volume."
[[ -z "${GUAC_PASSWORD:-}" ]] || fail "For custom DB credentials, create .env manually."

admin=${GUAC_ADMIN_USERNAME:-}
if [[ -z "$admin" ]]; then
  read -rp 'Guacamole admin username [guacadmin]: ' admin
  admin=${admin:-guacadmin}
fi
[[ "$admin" =~ ^[A-Za-z0-9_.-]{1,64}$ ]] || fail "Invalid administrator username."
password=${GUAC_ADMIN_PASSWORD:-}
if [[ -z "$password" ]]; then
  IFS= read -rsp 'Guacamole admin password (min 12 chars): ' password
  echo
fi
(( ${#password} >= 12 )) || fail "Administrator password must be at least 12 characters."

bind=${GUAC_BIND_ADDRESS:-}
if [[ -z "$bind" ]]; then
  read -rp 'Bind IPv4 address [127.0.0.1]: ' bind
  bind=${bind:-127.0.0.1}
fi
[[ "$bind" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || fail "Enter an IPv4 address; configure other address types manually."
IFS=. read -r a b c d <<< "$bind"
for octet in "$a" "$b" "$c" "$d"; do
  (( 10#$octet <= 255 )) || fail "Invalid IPv4 address."
done
port=${GUAC_PORT:-}
if [[ -z "$port" ]]; then
  read -rp 'Web UI port [8082]: ' port
  port=${port:-8082}
fi
[[ "$port" =~ ^[0-9]{1,5}$ ]] && (( 10#$port >= 1 && 10#$port <= 65535 )) || fail "Invalid port."
port=$((10#$port))
db=${GUAC_DATABASE:-guacamole_db}
dbuser=${GUAC_USERNAME:-guacamole_user}
[[ "$db" =~ ^[A-Za-z_][A-Za-z0-9_]{0,62}$ && "$dbuser" =~ ^[A-Za-z_][A-Za-z0-9_]{0,62}$ ]] || fail "Invalid database name or user; use manual configuration."

dbpassword=$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')
[[ "$dbpassword" =~ ^[a-f0-9]{64}$ && "$dbpassword" != "$password" ]] || fail "Could not generate a distinct database password."

# Write persistent settings atomically without overwriting existing secrets.
# Admin password is transient; it is not written to disk by this script.
umask 077
tmp=$(mktemp .env.tmp.XXXXXX)
trap 'rm -f -- "$tmp"' EXIT
cat > "$tmp" <<ENV
GUAC_DATABASE=$db
GUAC_USERNAME=$dbuser
GUAC_PASSWORD=$dbpassword
GUAC_ADMIN_PASSWORD=
GUAC_ADMIN_USERNAME=$admin
GUAC_BIND_ADDRESS=$bind
GUAC_PORT=$port
ENV
ln -- "$tmp" .env || fail "Could not create .env without overwriting."
rm -f -- "$tmp"
trap - EXIT
export GUAC_DATABASE="$db" GUAC_USERNAME="$dbuser" GUAC_PASSWORD="$dbpassword"
export GUAC_ADMIN_PASSWORD="$password" GUAC_ADMIN_USERNAME="$admin" GUAC_BIND_ADDRESS="$bind" GUAC_PORT="$port"
if ! docker compose up -d --wait --wait-timeout 120; then
  fail "Startup failed. Check docker compose logs postgres. Keep the database volume and see README for recovery."
fi
echo "Containers started. Web UI: http://$bind:$port/"
echo "Keep .env private; it contains the database password."
