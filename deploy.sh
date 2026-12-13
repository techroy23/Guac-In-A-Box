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
      '$') printf '%s' '$$' ;;
      *) printf '%s' "$ch" ;;
    esac
  done
  printf '"'
}

# Load automatic bootstrap-password cleanup helpers.
source scripts/clear-admin-password.sh

generate_only=false
clear_only=false
case "${1:-}" in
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
