#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
fail() { printf 'ERROR: %s\n' "$1" >&2; exit 1; }

# Escape double-quoted YAML and Compose's dollar interpolation independently.
# A character loop avoids sed replacement and shell expansion of user input.
yaml_string() {
  local value="$1" ch i
  printf '"'
  for ((i=0; i<${#value}; i++)); do
    ch=${value:i:1}
    case "$ch" in
      '\') printf '%s' '\\' ;;
      '"') printf '%s' '\"' ;;
      'case "${1:-}" in
  "") ;;
  --generate-only) generate_only=true ;;
  --clear-admin-password) clear_only=true ;;
  *) fail "Usage: bash deploy.sh [--generate-only | --clear-admin-password]" ;;
esac
(( $# <= 1 )) || fail "Unexpected arguments."
docker compose version >/dev/null
# Bind sources for newly generated Compose files live in these directories.
for required in db/initdb.sql scripts/set-admin-password.sh scripts/check-db.sh scripts/configure-web-port.sh; do
  [[ -f "$required" ]] || fail "Missing required project file: $required"
done
# The generated YAML is the only configuration. Do not load legacy .env.
export COMPOSE_DISABLE_ENV_FILE=1

if [[ -e docker-compose.yml || -L docker-compose.yml ]]; then
  [[ -f docker-compose.yml && ! -L docker-compose.yml ]] || fail "Expected a regular docker-compose.yml."
  # Inspect only service bind-mount sources in Compose's canonical YAML.
  # The private file may contain path-like text in passwords or comments.
  # Compose normalizes short/long mount syntax; awk emits only a fixed marker.
  if ! legacy_mount=$(docker compose -f docker-compose.yml config --format yaml --no-path-resolution |
    PROJECT_ROOT="$PWD" awk '
      function check_mount(    path, first) {
        if (mount_type != "bind") return
        path = mount_source
        first = substr(path, 1, 1)
        if ((first == "\"" || first == sprintf("%c", 39)) &&
            substr(path, length(path), 1) == first)
          path = substr(path, 2, length(path) - 2)
        sub(/^\.\//, "", path)
        if (index(path, ENVIRON["PROJECT_ROOT"] "/") == 1)
          path = substr(path, length(ENVIRON["PROJECT_ROOT"]) + 2)
        if (path == "initdb.sql" || path == "set-admin-password.sh" ||
            path == "check-db.sh" || path == "configure-web-port.sh") found = 1
      }
      /^services:$/ { in_services = 1; next }
      /^[^ ]/ { check_mount(); in_services = in_volumes = 0; mount_type = mount_source = "" }
      !in_services { next }
      /^  [^ ]/ { check_mount(); in_volumes = 0; mount_type = mount_source = ""; next }
      /^    [^ ]/ {
        check_mount()
        mount_type = mount_source = ""
        in_volumes = ($0 == "    volumes:")
        next
      }
      !in_volumes { next }
      /^      - / { check_mount(); mount_type = mount_source = "" }
      /^      - type: / { mount_type = substr($0, 15); next }
      /^        type: / { mount_type = substr($0, 15); next }
      /^        source: / { mount_source = substr($0, 17); next }
      /^      - source: / { mount_source = substr($0, 17); next }
      END { check_mount(); if (found) print "legacy" }
    '); then
    fail "Could not validate existing Compose configuration."
  fi
  [[ -z "$legacy_mount" ]] || fail "Legacy bind paths in docker-compose.yml. Update the four host-side paths as described in README.md before starting."
  chmod 600 docker-compose.yml
  if "$clear_only"; then
    clear_initial_password
    exit 0
  fi
  echo "Using existing docker-compose.yml; not changing credentials or settings."
  if "$generate_only"; then exit 0; fi
  docker compose -f docker-compose.yml up -d --wait --wait-timeout 180
  echo "Containers started. Check the configured web UI."
  exit 0
fi

if "$clear_only"; then fail "No existing docker-compose.yml to clean."; fi
if ! "$generate_only"; then
  command -v curl >/dev/null || fail "Install curl for automatic administrator login verification, or use --generate-only for manual setup."
fi

# Never generate new database credentials for an existing installation.
# Conservative check covers custom Compose project names too.
existing=$(docker volume ls --filter label=com.docker.compose.volume=guacamole-db-data --format '{{.Name}}')
[[ -z "$existing" ]] || fail "Existing Guacamole volume detected. Follow README migration instructions using ORIGINAL database credentials."
[[ ! -e .env && ! -L .env ]] || fail "Legacy .env detected. Follow README migration instructions; it will not be sourced or deleted."
[[ -z "${GUAC_PASSWORD:-}" ]] || fail "For a custom DB password, configure the Compose template manually."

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
[[ ! "$password" =~ [[:cntrl:]] ]] || fail "Control characters are not supported in passwords."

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
bind=$((10#$a)).$((10#$b)).$((10#$c)).$((10#$d))
port=${GUAC_PORT:-}
if [[ -z "$port" ]]; then
  read -rp 'Web UI port [3000]: ' port
  port=${port:-3000}
fi
[[ "$port" =~ ^[0-9]{1,5}$ ]] && (( 10#$port >= 1 && 10#$port <= 65535 )) || fail "Invalid port."
port=$((10#$port))
db=${GUAC_DATABASE:-guacamole_db}
dbuser=${GUAC_USERNAME:-guacamole_user}
[[ "$db" =~ ^[A-Za-z_][A-Za-z0-9_]{0,62}$ && "$dbuser" =~ ^[A-Za-z_][A-Za-z0-9_]{0,62}$ ]] || fail "Invalid database name or user; configure manually."
dbpassword=$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')
[[ "$dbpassword" =~ ^[a-f0-9]{64}$ && "$dbpassword" != "$password" ]] || fail "Could not generate a distinct database password."

# Render only known template lines, retaining every explanatory comment.
# Validate before publishing; never print the resolved configuration.
umask 077
tmp=$(mktemp .docker-compose.tmp.XXXXXX)
trap 'rm -f -- "$tmp"' EXIT
replaced=0
while IFS= read -r line || [[ -n "$line" ]]; do
  case "$line" in
    '      POSTGRES_DB: &db-name "guacamole_db"')
      printf '      POSTGRES_DB: &db-name %s\n' "$(yaml_string "$db")" ;;
    '      POSTGRES_USER: &db-user "guacamole_user"')
      printf '      POSTGRES_USER: &db-user %s\n' "$(yaml_string "$dbuser")" ;;
    '      POSTGRES_PASSWORD: &db-password ""')
      printf '      POSTGRES_PASSWORD: &db-password %s\n' "$(yaml_string "$dbpassword")" ;;
    '      GUAC_ADMIN_USERNAME: "guacadmin"')
      printf '      GUAC_ADMIN_USERNAME: %s\n' "$(yaml_string "$admin")" ;;
    '      GUAC_ADMIN_PASSWORD: ""')
      printf '      GUAC_ADMIN_PASSWORD: %s\n' "$(yaml_string "$password")" ;;
    '      - "127.0.0.1:3000:3000"')
      printf '      - "%s:%s:3000"\n' "$bind" "$port" ;;
    *) printf '%s\n' "$line"; continue ;;
  esac
  replaced=$((replaced+1))
done < docker-compose.example.yml > "$tmp"
(( replaced == 6 )) || fail "Unexpected template format; no configuration written."
docker compose -f "$tmp" config --quiet || fail "Generated Compose configuration is invalid."
ln -- "$tmp" docker-compose.yml || fail "Could not create configuration without overwriting."
rm -f -- "$tmp"
trap - EXIT
echo "Created private docker-compose.yml (mode 600)."
if "$generate_only"; then exit 0; fi

if ! docker compose -f docker-compose.yml up -d --wait --wait-timeout 180; then
  fail "Startup failed. Keep docker-compose.yml and database volume; inspect docker compose logs postgres."
fi
echo "Containers started. Web UI: http://$bind:$port/"
clear_initial_password
) printf '%s' '$' ;;
      *) printf '%s' "$ch" ;;
    esac
  done
  printf '"'
}

# Verify real Guacamole API authentication without printing the password or token.
# The initial password is sent via stdin, not a curl command-line argument.
verify_admin_login() {
  local endpoint="$1" user="$2" secret="$3" response i
  for ((i=1; i<=30; i++)); do
    if response=$(printf '%s' "$secret" | curl --disable --noproxy '*' \
      --silent --fail --connect-timeout 3 --max-time 5 \
      --data-urlencode "username=$user" --data-urlencode 'password@-' \
      "$endpoint" 2>/dev/null) &&
      [[ "$response" =~ \"authToken\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9_-]+)\" ]]; then
      # Revoke the temporary test session; keep its token off the command line.
      printf 'url = "%s/%s"\n' "$endpoint" "${BASH_REMATCH[1]}" |
        curl --disable --noproxy '*' --silent --fail --max-time 5 \
          --request DELETE --config - >/dev/null 2>&1 || true
      return 0
    fi
    sleep 2
  done
  return 1
}

# Only edit the exact scalar written by this installer, never arbitrary YAML.
# Called for fresh setup, or explicitly for an existing running installation.
clear_initial_password() {
  local user secret mapping address endpoint expected line tmp count=0 fingerprint
  command -v curl >/dev/null || fail "curl is required for automatic login verification."
  user=$(docker compose -f docker-compose.yml exec -T postgres printenv GUAC_ADMIN_USERNAME) ||
    fail "Could not read initial administrator name from the running database container."
  secret=$(docker compose -f docker-compose.yml exec -T postgres printenv GUAC_ADMIN_PASSWORD) ||
    fail "Could not read initial administrator password from the running database container."
  if [[ -z "$secret" ]]; then
    grep -Fxq '      GUAC_ADMIN_PASSWORD: ""' docker-compose.yml ||
      fail "Container password is empty but the Compose file differs; verify the configuration manually."
    echo "Initial administrator password is already cleared."
    return 0
  fi
  mapping=$(docker compose -f docker-compose.yml port guacamole 3000) ||
    fail "Could not find the published Guacamole port."
  [[ "$mapping" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}:[0-9]{1,5}$ ]] ||
    fail "Automatic cleanup requires a single published IPv4 web port."
  address="${mapping%:*}"
  [[ "$address" != 0.0.0.0 ]] || address=127.0.0.1
  endpoint="http://$address:${mapping##*:}/api/tokens"
  expected="      GUAC_ADMIN_PASSWORD: $(yaml_string "$secret")"
  fingerprint=$(sha256sum docker-compose.yml)
  echo "Verifying administrator login before removing the bootstrap password..."
  verify_admin_login "$endpoint" "$user" "$secret" ||
    fail "Login could not be verified. The stack remains running and the initial password is unchanged. Verify manually or retry with --clear-admin-password."

  # Atomic replacement, mode 600, preserving other values and comments.
  # Refuse unfamiliar/custom YAML instead of risking unintended edits.
  umask 077
  tmp=$(mktemp .docker-compose.tmp.XXXXXX)
  trap "rm -f -- $(printf '%q' "$tmp")" EXIT
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" == "$expected" ]]; then
      printf '%s\n' '      GUAC_ADMIN_PASSWORD: ""'
      count=$((count+1))
    else
      printf '%s\n' "$line"
    fi
  done < docker-compose.yml > "$tmp"
  (( count == 1 )) || fail "Expected one installer-generated admin password field. Clear it manually after login."
  docker compose -f "$tmp" config --quiet || fail "Cleaned configuration is invalid; original retained."
  [[ "$(sha256sum docker-compose.yml)" == "$fingerprint" ]] ||
    fail "Compose file changed during verification; original retained. Retry cleanup."
  mv -f -- "$tmp" docker-compose.yml
  trap - EXIT
  # Recreate only PostgreSQL to remove the old container environment.
  # The named volume is reused; no volume deletion or password rotation.
  docker compose -f docker-compose.yml up -d --wait --wait-timeout 180 postgres ||
    fail "Password cleared from Compose, but database recreation failed. Retry docker compose up -d --wait."
  local remaining
  remaining=$(docker compose -f docker-compose.yml exec -T postgres printenv GUAC_ADMIN_PASSWORD) ||
    fail "Could not verify the recreated database container environment."
  [[ -z "$remaining" ]] ||
    fail "Database container still contains an initial password; inspect its configuration."
  verify_admin_login "$endpoint" "$user" "$secret" ||
    fail "Initial password removed, but post-recreation login could not be verified. Check service logs; keep the existing database volume."
  echo "Administrator login verified. Initial password removed from Compose and the database container."
}

generate_only=false
clear_only=false
case "${1:-}" in
  "") ;;
  --generate-only) generate_only=true ;;
  *) fail "Usage: bash deploy.sh [--generate-only]" ;;
esac
(( $# <= 1 )) || fail "Unexpected arguments."
docker compose version >/dev/null
# Bind sources for newly generated Compose files live in these directories.
for required in db/initdb.sql scripts/set-admin-password.sh scripts/check-db.sh scripts/configure-web-port.sh; do
  [[ -f "$required" ]] || fail "Missing required project file: $required"
done
# The generated YAML is the only configuration. Do not load legacy .env.
export COMPOSE_DISABLE_ENV_FILE=1

if [[ -e docker-compose.yml || -L docker-compose.yml ]]; then
  [[ -f docker-compose.yml && ! -L docker-compose.yml ]] || fail "Expected a regular docker-compose.yml."
  # Inspect only service bind-mount sources in Compose's canonical YAML.
  # The private file may contain path-like text in passwords or comments.
  # Compose normalizes short/long mount syntax; awk emits only a fixed marker.
  if ! legacy_mount=$(docker compose -f docker-compose.yml config --format yaml --no-path-resolution |
    PROJECT_ROOT="$PWD" awk '
      function check_mount(    path, first) {
        if (mount_type != "bind") return
        path = mount_source
        first = substr(path, 1, 1)
        if ((first == "\"" || first == sprintf("%c", 39)) &&
            substr(path, length(path), 1) == first)
          path = substr(path, 2, length(path) - 2)
        sub(/^\.\//, "", path)
        if (index(path, ENVIRON["PROJECT_ROOT"] "/") == 1)
          path = substr(path, length(ENVIRON["PROJECT_ROOT"]) + 2)
        if (path == "initdb.sql" || path == "set-admin-password.sh" ||
            path == "check-db.sh" || path == "configure-web-port.sh") found = 1
      }
      /^services:$/ { in_services = 1; next }
      /^[^ ]/ { check_mount(); in_services = in_volumes = 0; mount_type = mount_source = "" }
      !in_services { next }
      /^  [^ ]/ { check_mount(); in_volumes = 0; mount_type = mount_source = ""; next }
      /^    [^ ]/ {
        check_mount()
        mount_type = mount_source = ""
        in_volumes = ($0 == "    volumes:")
        next
      }
      !in_volumes { next }
      /^      - / { check_mount(); mount_type = mount_source = "" }
      /^      - type: / { mount_type = substr($0, 15); next }
      /^        type: / { mount_type = substr($0, 15); next }
      /^        source: / { mount_source = substr($0, 17); next }
      /^      - source: / { mount_source = substr($0, 17); next }
      END { check_mount(); if (found) print "legacy" }
    '); then
    fail "Could not validate existing Compose configuration."
  fi
  [[ -z "$legacy_mount" ]] || fail "Legacy bind paths in docker-compose.yml. Update the four host-side paths as described in README.md before starting."
  chmod 600 docker-compose.yml
  echo "Using existing docker-compose.yml; not changing credentials or settings."
  if "$generate_only"; then exit 0; fi
  docker compose -f docker-compose.yml up -d --wait --wait-timeout 180
  echo "Containers started. Check the configured web UI."
  exit 0
fi

# Never generate new database credentials for an existing installation.
# Conservative check covers custom Compose project names too.
existing=$(docker volume ls --filter label=com.docker.compose.volume=guacamole-db-data --format '{{.Name}}')
[[ -z "$existing" ]] || fail "Existing Guacamole volume detected. Follow README migration instructions using ORIGINAL database credentials."
[[ ! -e .env && ! -L .env ]] || fail "Legacy .env detected. Follow README migration instructions; it will not be sourced or deleted."
[[ -z "${GUAC_PASSWORD:-}" ]] || fail "For a custom DB password, configure the Compose template manually."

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
[[ ! "$password" =~ [[:cntrl:]] ]] || fail "Control characters are not supported in passwords."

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
bind=$((10#$a)).$((10#$b)).$((10#$c)).$((10#$d))
port=${GUAC_PORT:-}
if [[ -z "$port" ]]; then
  read -rp 'Web UI port [3000]: ' port
  port=${port:-3000}
fi
[[ "$port" =~ ^[0-9]{1,5}$ ]] && (( 10#$port >= 1 && 10#$port <= 65535 )) || fail "Invalid port."
port=$((10#$port))
db=${GUAC_DATABASE:-guacamole_db}
dbuser=${GUAC_USERNAME:-guacamole_user}
[[ "$db" =~ ^[A-Za-z_][A-Za-z0-9_]{0,62}$ && "$dbuser" =~ ^[A-Za-z_][A-Za-z0-9_]{0,62}$ ]] || fail "Invalid database name or user; configure manually."
dbpassword=$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')
[[ "$dbpassword" =~ ^[a-f0-9]{64}$ && "$dbpassword" != "$password" ]] || fail "Could not generate a distinct database password."

# Render only known template lines, retaining every explanatory comment.
# Validate before publishing; never print the resolved configuration.
umask 077
tmp=$(mktemp .docker-compose.tmp.XXXXXX)
trap 'rm -f -- "$tmp"' EXIT
replaced=0
while IFS= read -r line || [[ -n "$line" ]]; do
  case "$line" in
    '      POSTGRES_DB: &db-name "guacamole_db"')
      printf '      POSTGRES_DB: &db-name %s\n' "$(yaml_string "$db")" ;;
    '      POSTGRES_USER: &db-user "guacamole_user"')
      printf '      POSTGRES_USER: &db-user %s\n' "$(yaml_string "$dbuser")" ;;
    '      POSTGRES_PASSWORD: &db-password ""')
      printf '      POSTGRES_PASSWORD: &db-password %s\n' "$(yaml_string "$dbpassword")" ;;
    '      GUAC_ADMIN_USERNAME: "guacadmin"')
      printf '      GUAC_ADMIN_USERNAME: %s\n' "$(yaml_string "$admin")" ;;
    '      GUAC_ADMIN_PASSWORD: ""')
      printf '      GUAC_ADMIN_PASSWORD: %s\n' "$(yaml_string "$password")" ;;
    '      - "127.0.0.1:3000:3000"')
      printf '      - "%s:%s:3000"\n' "$bind" "$port" ;;
    *) printf '%s\n' "$line"; continue ;;
  esac
  replaced=$((replaced+1))
done < docker-compose.example.yml > "$tmp"
(( replaced == 6 )) || fail "Unexpected template format; no configuration written."
docker compose -f "$tmp" config --quiet || fail "Generated Compose configuration is invalid."
ln -- "$tmp" docker-compose.yml || fail "Could not create configuration without overwriting."
rm -f -- "$tmp"
trap - EXIT
echo "Created private docker-compose.yml (mode 600)."
if "$generate_only"; then exit 0; fi

if ! docker compose -f docker-compose.yml up -d --wait --wait-timeout 180; then
  fail "Startup failed. Keep docker-compose.yml and database volume; inspect docker compose logs postgres."
fi
echo "Containers started. Web UI: http://$bind:$port/"
echo "After verifying login, clear GUAC_ADMIN_PASSWORD in docker-compose.yml and recreate the stack."
