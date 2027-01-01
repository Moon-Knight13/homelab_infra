#!/usr/bin/env bash
# healthcheck-failover.sh — run on Frame via cron.
# Checks if Legion T3 is reachable. If not, starts local T3 as failover.
# When Legion recovers, stops local T3 and returns to client mode.
#
# Install on Frame:
#   crontab -e
#   */5 * * * * /path/to/healthcheck-failover.sh
#
# Requires: LEGION_T3_URL, NODE_EXTRA_CA_CERTS (if mkcert)
set -euo pipefail

LEGION_URL="${LEGION_T3_URL:-https://t3.home.lab}"
HEALTH_ENDPOINT="${LEGION_URL}/.well-known/t3/environment"
STATE_FILE="$HOME/.t3/failover-state"
LOG_FILE="$HOME/.t3/userdata/logs/failover.log"

export NODE_EXTRA_CA_CERTS="${NODE_EXTRA_CA_CERTS:-/usr/local/share/ca-certificates/mkcert-legion.crt}"

_log() { echo "$(date -Iseconds) $*" >> "$LOG_FILE"; }

mkdir -p "$(dirname "$STATE_FILE")" "$(dirname "$LOG_FILE")"

CURRENT_STATE=$(cat "$STATE_FILE" 2>/dev/null || echo "client")

if curl -fsS --connect-timeout 10 "$HEALTH_ENDPOINT" >/dev/null 2>&1; then
    # Legion reachable
    if [[ "$CURRENT_STATE" == "failover" ]]; then
        _log "Legion recovered. Stopping local T3 failover."
        systemctl --user stop t3code 2>/dev/null || true
        systemctl --user disable t3code 2>/dev/null || true
        echo "client" > "$STATE_FILE"
    fi
else
    # Legion unreachable
    if [[ "$CURRENT_STATE" != "failover" ]]; then
        _log "Legion unreachable. Starting local T3 failover."
        systemctl --user enable --now t3code 2>/dev/null || true
        echo "failover" > "$STATE_FILE"
    fi
fi
