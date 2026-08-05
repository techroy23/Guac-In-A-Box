#!/bin/bash
set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR"

MIN_PASSWORD_LENGTH=12
DEFAULT_PORT=8082
DEFAULT_BIND=0.0.0.0

fail() {
  echo "ERROR: $1" >&2
  exit 1
}

require_strong_password() {
  local label="$1"
  local value="$2"
  if [ ${#value} -lt "$MIN_PASSWORD_LENGTH" ]; then
    fail "$label must be at least $MIN_PASSWORD_LENGTH characters (got ${#value})."
  fi
}

# 1) Admin username (default: stock 'guacadmin'; rename applied by set-admin-password.sh)
if [ -n "$GUAC_ADMIN_USERNAME" ]; then
  ADMIN_USERNAME="$GUAC_ADMIN_USERNAME"
else
  read -rp "Guacamole admin username [guacadmin]: " ADMIN_USERNAME
  ADMIN_USERNAME="${ADMIN_USERNAME:-guacadmin}"
fi
if ! [[ "$ADMIN_USERNAME" =~ ^[A-Za-z0-9_.-]{1,64}$ ]]; then
  fail "Invalid admin username '$ADMIN_USERNAME' (allowed: A-Z a-z 0-9 _ . -)."
fi
export GUAC_ADMIN_USERNAME="$ADMIN_USERNAME"

# 2) Admin password. PostgreSQL reuses the same password - the database is only
#    reachable inside the Docker network, so it does not leak externally.
if [ -n "$GUAC_ADMIN_PASSWORD" ]; then
  ADMIN_PW="$GUAC_ADMIN_PASSWORD"
else
  read -rsp "Guacamole admin password (min ${MIN_PASSWORD_LENGTH} chars): " ADMIN_PW
  echo ""
fi
require_strong_password "Guacamole admin password" "$ADMIN_PW"
export GUAC_ADMIN_PASSWORD="$ADMIN_PW"
export GUAC_PASSWORD="$ADMIN_PW"

# 3) Bind address (default: 0.0.0.0 - all interfaces, for LAN access)
if [ -n "$GUAC_BIND_ADDRESS" ]; then
  BIND_ADDRESS="$GUAC_BIND_ADDRESS"
else
  read -rp "Bind address [${DEFAULT_BIND}]: " BIND_ADDRESS
  BIND_ADDRESS="${BIND_ADDRESS:-$DEFAULT_BIND}"
fi
export GUAC_BIND_ADDRESS="$BIND_ADDRESS"

# 4) Web UI port (default: 8082)
if [ -n "$GUAC_PORT" ]; then
  PORT="$GUAC_PORT"
else
  read -rp "Web UI port [${DEFAULT_PORT}]: " PORT
  PORT="${PORT:-$DEFAULT_PORT}"
fi
if ! [[ "$PORT" =~ ^[0-9]+$ ]] || [ "$PORT" -lt 1 ] || [ "$PORT" -gt 65535 ]; then
  fail "Invalid port '$PORT' (must be 1-65535)."
fi
export GUAC_PORT="$PORT"

echo ""
echo "Starting Guacamole..."
docker compose up -d

echo ""
echo "Guacamole web UI: http://${GUAC_BIND_ADDRESS}:${GUAC_PORT}"
