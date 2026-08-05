#!/bin/bash
set -e

# Runs once during Postgres first-boot init (mounted as
# /docker-entrypoint-initdb.d/99-set-admin-password.sh, after 01-initdb.sql).
#
# Bootstraps the admin account:
#   1. Renames the stock 'guacadmin' user to $GUAC_ADMIN_USERNAME
#      (default: 'guacadmin') so you are not stuck with the well-known
#      default login name.
#   2. Overwrites the stock 'guacadmin' password with $GUAC_ADMIN_PASSWORD.
#
# Fails loudly instead of leaving the stock default credentials active.

if [ -z "$GUAC_ADMIN_PASSWORD" ]; then
  echo "ERROR: GUAC_ADMIN_PASSWORD is not set — refusing to leave the default guacadmin password." >&2
  exit 1
fi

if [ ${#GUAC_ADMIN_PASSWORD} -lt 12 ]; then
  echo "ERROR: GUAC_ADMIN_PASSWORD must be at least 12 characters (got ${#GUAC_ADMIN_PASSWORD})." >&2
  exit 1
fi

ADMIN_USERNAME="${GUAC_ADMIN_USERNAME:-guacadmin}"

if ! [[ "$ADMIN_USERNAME" =~ ^[A-Za-z0-9_.-]{1,64}$ ]]; then
  echo "ERROR: GUAC_ADMIN_USERNAME '$ADMIN_USERNAME' contains invalid characters (allowed: A-Z a-z 0-9 _ . -)." >&2
  exit 1
fi

SALT=$(dd if=/dev/urandom bs=32 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n' | tr 'a-f' 'A-F')
HASH=$(printf '%s%s' "$GUAC_ADMIN_PASSWORD" "$SALT" | sha256sum | cut -d' ' -f1 | tr 'a-f' 'A-F')

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<SQL
-- Rename the stock admin user if a custom username was requested.
-- Permissions are keyed by entity_id, so the rename keeps every grant intact.
UPDATE guacamole_entity
SET name = '$ADMIN_USERNAME'
WHERE name = 'guacadmin' AND type = 'USER'
  AND '$ADMIN_USERNAME' <> 'guacadmin';

-- Set the admin password (looked up by the possibly-renamed username).
UPDATE guacamole_user
SET
  password_hash = decode('$HASH', 'hex'),
  password_salt = decode('$SALT', 'hex'),
  password_date = CURRENT_TIMESTAMP
WHERE entity_id = (
    SELECT entity_id FROM guacamole_entity
    WHERE name = '$ADMIN_USERNAME' AND type = 'USER'
);
SQL

echo "Bootstrapped admin user '$ADMIN_USERNAME' with a fresh password"
