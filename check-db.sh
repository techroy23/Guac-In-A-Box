#!/bin/sh
# The temporary init server listens on Unix sockets only. Check via TCP,
# using the network address (not localhost, which may use trust authentication),
# configured DB credentials, schema and administrator grants.
# Reject the exact stock hash on legacy installations as an extra safeguard.
set -eu
[ -n "${POSTGRES_PASSWORD:-}" ]
result=$(PGPASSWORD="$POSTGRES_PASSWORD" PGCONNECT_TIMEOUT=3 psql -X -w \
  -h guacamole-db -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v ON_ERROR_STOP=1 -At <<'SQL'
SELECT EXISTS (SELECT 1 FROM guacamole_user)
   AND EXISTS (SELECT 1 FROM guacamole_system_permission WHERE permission = 'ADMINISTER')
   AND NOT EXISTS (
       SELECT 1 FROM guacamole_user
       WHERE password_hash = decode('CA458A7D494E3BE824F5E1E175A1556C0F8EEF2C2D7DF3633BEC4A29C4411960', 'hex')
   );
SQL
)
[ "$result" = t ]
