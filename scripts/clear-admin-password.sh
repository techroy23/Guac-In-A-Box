#!/bin/bash
# Sourced by deploy.sh; uses its fail() and yaml_string() helpers.
# Never log the password or authentication token.
verify_admin_login() {
  local endpoint="$1" user="$2" secret="$3" response i
  for ((i=1; i<=30; i++)); do
    if response=$(printf '%s' "$secret" | curl --disable --noproxy '*' \
      --silent --fail --connect-timeout 3 --max-time 5 \
      --data-urlencode "username=$user" --data-urlencode 'password@-' \
      "$endpoint" 2>/dev/null) &&
      [[ "$response" =~ \"authToken\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9_-]+)\" ]]; then
      # Revoke the temporary test session without placing its token in argv.
      printf 'url = "%s/%s"\n' "$endpoint" "${BASH_REMATCH[1]}" |
        curl --disable --noproxy '*' --silent --fail --max-time 5 \
          --request DELETE --config - >/dev/null 2>&1 || true
      return 0
    fi
    sleep 2
  done
  return 1
}

# Only edit the exact scalar written by our installer. Custom YAML or
# non-ROOT contexts require manual cleanup.
clear_initial_password() (
  set -euo pipefail
  local user secret mapping address endpoint expected line tmp count=0 fingerprint remaining context
  command -v curl >/dev/null || fail "curl is required for automatic login verification."
  context=$(docker compose -f docker-compose.yml exec -T guacamole printenv WEBAPP_CONTEXT) ||
    fail "Could not read the running web context."
  [[ "$context" == ROOT ]] || fail "Automatic cleanup requires the ROOT web context; see README."
  user=$(docker compose -f docker-compose.yml exec -T postgres printenv GUAC_ADMIN_USERNAME) ||
    fail "Could not read the running initial administrator name."
  secret=$(docker compose -f docker-compose.yml exec -T postgres printenv GUAC_ADMIN_PASSWORD) ||
    fail "Could not read the running initial administrator password."
  if [[ -z "$secret" ]]; then
    grep -Fxq '      GUAC_ADMIN_PASSWORD: ""' docker-compose.yml ||
      fail "Container password is empty but Compose differs; verify manually."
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

  # Atomic replacement with mode 600. Preserve other values and comments.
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
  # Recreate only PostgreSQL. Keep the named volume and actual passwords.
  docker compose -f docker-compose.yml up -d --wait --wait-timeout 180 postgres ||
    fail "Password cleared from Compose, but database recreation failed. Retry docker compose up -d --wait."
  remaining=$(docker compose -f docker-compose.yml exec -T postgres printenv GUAC_ADMIN_PASSWORD) ||
    fail "Could not verify recreated database container environment."
  [[ -z "$remaining" ]] || fail "Database container still contains an initial password."
  verify_admin_login "$endpoint" "$user" "$secret" ||
    fail "Initial password removed, but post-recreation login could not be verified. Check service logs; keep the existing database volume."
  echo "Administrator login verified. Initial password removed from Compose and the database container."
)
