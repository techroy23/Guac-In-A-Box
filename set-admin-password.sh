#!/bin/bash
# Sourced by the official PostgreSQL entrypoint during first initialization.
# Use a subshell so our shell options do not leak into that entrypoint.
(
set -euo pipefail
admin=${GUAC_ADMIN_USERNAME:-guacadmin}
password=${GUAC_ADMIN_PASSWORD:-}
if ! [[ "$admin" =~ ^[A-Za-z0-9_.-]{1,64}$ ]]; then
  echo "ERROR: invalid administrator username." >&2
  exit 1
fi
if (( ${#password} < 12 || ${#POSTGRES_PASSWORD} < 12 )); then
  echo "ERROR: both passwords must be at least 12 characters." >&2
  exit 1
fi
if [[ "$password" == "$POSTGRES_PASSWORD" ]]; then
  echo "ERROR: use separate administrator and database passwords." >&2
  exit 1
fi

# Apache Guacamole JDBC: SHA-256(password + uppercase hexadecimal salt).
salt=$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n' | tr 'a-f' 'A-F')
hash=$(printf '%s%s' "$password" "$salt" | sha256sum | cut -d' ' -f1)
[[ "$salt" =~ ^[A-F0-9]{64}$ && "$hash" =~ ^[a-f0-9]{64}$ ]]

# No stock administrator is ever created. Insert all account rows and grants
# atomically, using the same permissions as Apache's 002-create-admin-user.sql.
psql -X -w -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
  -v admin="$admin" -v hash="$hash" -v salt="$salt" <<'SQL'
BEGIN;
INSERT INTO guacamole_entity (name, type) VALUES (:'admin', 'USER');

INSERT INTO guacamole_user (entity_id, password_hash, password_salt, password_date)
SELECT entity_id, decode(:'hash', 'hex'), decode(:'salt', 'hex'), CURRENT_TIMESTAMP
FROM guacamole_entity WHERE name = :'admin' AND type = 'USER';

INSERT INTO guacamole_system_permission (entity_id, permission)
SELECT entity_id, permission::guacamole_system_permission_type
FROM guacamole_entity
CROSS JOIN (VALUES ('CREATE_CONNECTION'), ('CREATE_CONNECTION_GROUP'),
  ('CREATE_SHARING_PROFILE'), ('CREATE_USER'), ('CREATE_USER_GROUP'),
  ('ADMINISTER')) AS permissions(permission)
WHERE name = :'admin' AND type = 'USER';

INSERT INTO guacamole_user_permission (entity_id, affected_user_id, permission)
SELECT e.entity_id, u.user_id, permission::guacamole_object_permission_type
FROM guacamole_entity e JOIN guacamole_user u ON u.entity_id = e.entity_id
CROSS JOIN (VALUES ('READ'), ('UPDATE'), ('ADMINISTER')) AS permissions(permission)
WHERE e.name = :'admin' AND e.type = 'USER';
COMMIT;
SQL
echo "Bootstrapped Guacamole administrator."
)
