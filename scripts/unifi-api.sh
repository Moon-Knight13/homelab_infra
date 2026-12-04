#!/usr/bin/env bash
# UniFi Network API helper — sources credentials from .env, manages cookie auth.
# Read-only by design: uses a view-only service account.
# Usage: source scripts/unifi-api.sh; unifi_get /proxy/network/api/s/default/rest/firewallrule
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COOKIE_JAR="${TMPDIR:-/tmp}/unifi_cookie_$(id -u).txt"

_unifi_load_env() {
    local env_file="$PROJECT_DIR/.env"
    if [[ ! -f "$env_file" ]]; then
        echo "ERROR: $env_file not found. Copy .env.example and fill in values." >&2
        return 1
    fi
    set -a
    # shellcheck source=/dev/null
    source "$env_file"
    set +a

    if [[ -z "${UNIFI_HOST:-}" || -z "${UNIFI_USERNAME:-}" || -z "${UNIFI_PASSWORD:-}" ]]; then
        echo "ERROR: UNIFI_HOST, UNIFI_USERNAME, UNIFI_PASSWORD must be set in .env" >&2
        return 1
    fi
}

unifi_login() {
    _unifi_load_env || return 1
    local resp
    resp=$(curl -ks -X POST "${UNIFI_HOST}/api/auth/login" \
        -H 'Content-Type: application/json' \
        --data-binary "{\"username\":\"${UNIFI_USERNAME}\",\"password\":\"${UNIFI_PASSWORD}\"}" \
        -c "$COOKIE_JAR" \
        -w "\n%{http_code}" 2>&1)

    local http_code
    http_code=$(echo "$resp" | tail -1)
    if [[ "$http_code" != "200" ]]; then
        echo "ERROR: UniFi login failed (HTTP $http_code)" >&2
        echo "$resp" | head -1 >&2
        return 1
    fi
    echo "Logged in to ${UNIFI_HOST} as ${UNIFI_USERNAME}" >&2
}

unifi_get() {
    local path="$1"
    if [[ ! -f "$COOKIE_JAR" ]]; then
        unifi_login || return 1
    fi
    local resp
    resp=$(curl -ks -b "$COOKIE_JAR" "${UNIFI_HOST}${path}" -w "\n%{http_code}" 2>&1)
    local http_code
    http_code=$(echo "$resp" | tail -1)
    if [[ "$http_code" == "401" ]]; then
        unifi_login || return 1
        resp=$(curl -ks -b "$COOKIE_JAR" "${UNIFI_HOST}${path}" -w "\n%{http_code}" 2>&1)
        http_code=$(echo "$resp" | tail -1)
    fi
    if [[ "$http_code" != "200" ]]; then
        echo "ERROR: GET $path failed (HTTP $http_code)" >&2
        return 1
    fi
    echo "$resp" | sed '$d'
}

unifi_logout() {
    if [[ -f "$COOKIE_JAR" ]]; then
        curl -ks -X POST "${UNIFI_HOST}/api/auth/logout" -b "$COOKIE_JAR" >/dev/null 2>&1 || true
        rm -f "$COOKIE_JAR"
    fi
}

# Auto-login when sourced with UNIFI_AUTO_LOGIN=1
if [[ "${UNIFI_AUTO_LOGIN:-}" == "1" ]]; then
    unifi_login
fi
