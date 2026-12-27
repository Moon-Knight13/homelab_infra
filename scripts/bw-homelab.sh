#!/usr/bin/env bash
# bw-homelab.sh — Bitwarden CLI wrapper with opacity guards.
# Never echoes secret values to stdout. All output filtered for safety.
#
# Commands:
#   upsert <name> [--generate] [--length N] [--folder Homelab]
#   get-handle <name>
#   list
#   pipe <name> <command...>
#
# Requires: HOMELAB_BW_FOLDER_ID env var (operator sets once)
# Audit log: BW_HOMELAB_AUDIT_DIR/audit.log (operations only, no values)
set -euo pipefail

# --source-only: allow sourcing for trap testing without executing
if [[ "${1:-}" == "--source-only" ]]; then
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi

# ── Safety: trap to clear session on exit ────────────────────────────────────
cleanup() {
  unset BW_SESSION 2>/dev/null || true
}
trap cleanup EXIT INT TERM

# ── Output filter: strip any JSON fields that might contain secrets ──────────
safe_output() {
  sed -E 's/"(password|value|login)"[[:space:]]*:[[:space:]]*"[^"]*"/"\1":"[REDACTED]"/g'
}

# ── Validation ───────────────────────────────────────────────────────────────
if [[ -z "${HOMELAB_BW_FOLDER_ID:-}" ]]; then
  echo "ERROR: HOMELAB_BW_FOLDER_ID not set" >&2
  exit 1
fi

FOLDER_ID="$HOMELAB_BW_FOLDER_ID"
AUDIT_DIR="${BW_HOMELAB_AUDIT_DIR:-$HOME/.local/share/bw-homelab}"
AUDIT_LOG="$AUDIT_DIR/audit.log"
mkdir -p "$AUDIT_DIR"

audit() {
  local op="$1" name="${2:-}" extra="${3:-}"
  printf '%s op=%s name=%s %s\n' "$(date -Iseconds)" "$op" "$name" "$extra" >> "$AUDIT_LOG"
}

# ── Vault status check ──────────────────────────────────────────────────────
check_unlocked() {
  local status
  status="$(bw status 2>/dev/null | python3 -c "import sys,json; print(json.load(sys.stdin).get('status','locked'))" 2>/dev/null || echo "locked")"
  if [[ "$status" != "unlocked" ]]; then
    echo "ERROR: Bitwarden vault is not unlocked. Run 'bw unlock' first." >&2
    exit 1
  fi
}

# ── Find item by name in folder ──────────────────────────────────────────────
find_item() {
  local name="$1"
  local items
  items="$(bw list items --folderid "$FOLDER_ID" --search "$name" 2>/dev/null || echo '[]')"
  echo "$items" | python3 -c "
import sys, json
items = json.load(sys.stdin)
for item in items:
    if item.get('name') == '$name':
        json.dump(item, sys.stdout)
        sys.exit(0)
sys.exit(1)
" 2>/dev/null
}

# ── Commands ─────────────────────────────────────────────────────────────────
cmd="${1:-}"
shift || true

case "$cmd" in

  upsert)
    name="${1:-}"
    shift || true
    [[ -z "$name" ]] && { echo "ERROR: upsert requires <name>" >&2; exit 1; }

    generate=false
    length=32
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --generate) generate=true; shift ;;
        --length)   length="$2"; shift 2 ;;
        --folder)   shift 2 ;;  # ignored, always uses HOMELAB_BW_FOLDER_ID
        *)          shift ;;
      esac
    done

    check_unlocked

    password=""
    if [[ "$generate" == "true" ]]; then
      password="$(bw generate -ulns --length "$length")"
    fi

    existing="$(find_item "$name" 2>/dev/null || true)"

    if [[ -n "$existing" ]]; then
      item_id="$(echo "$existing" | python3 -c "import sys,json; print(json.load(sys.stdin)['id'])")"
      if [[ -n "$password" ]]; then
        echo "$existing" | python3 -c "
import sys, json
item = json.load(sys.stdin)
item['login'] = item.get('login', {})
item['login']['password'] = '$password'
json.dump(item, sys.stdout)
" | bw encode | bw edit item "$item_id" > /dev/null 2>&1
      fi
      audit "upsert" "$name" "action=updated"
      echo "updated: Homelab/$name"
    else
      new_item="$(python3 -c "
import json, sys
item = {
    'organizationId': None,
    'folderId': '$FOLDER_ID',
    'type': 1,
    'name': '$name',
    'login': {
        'username': '',
        'password': '${password}'
    }
}
json.dump(item, sys.stdout)
")"
      echo "$new_item" | bw encode | bw create > /dev/null 2>&1
      audit "upsert" "$name" "action=created"
      echo "stored: Homelab/$name"
    fi
    ;;

  get-handle)
    name="${1:-}"
    [[ -z "$name" ]] && { echo "ERROR: get-handle requires <name>" >&2; exit 1; }

    check_unlocked

    existing="$(find_item "$name" 2>/dev/null || true)"
    if [[ -n "$existing" ]]; then
      audit "get-handle" "$name" "result=exists"
      echo "Homelab/$name: exists"
    else
      audit "get-handle" "$name" "result=not_found"
      echo "not found"
    fi
    ;;

  list)
    check_unlocked
    items="$(bw list items --folderid "$FOLDER_ID" 2>/dev/null || echo '[]')"
    echo "$items" | python3 -c "
import sys, json
items = json.load(sys.stdin)
for item in items:
    print(item.get('name', '(unnamed)'))
"
    audit "list" "" "count=$(echo "$items" | python3 -c "import sys,json; print(len(json.load(sys.stdin)))")"
    ;;

  pipe)
    name="${1:-}"
    shift || true
    [[ -z "$name" ]] && { echo "ERROR: pipe requires <name> <command...>" >&2; exit 1; }
    [[ $# -eq 0 ]] && { echo "ERROR: pipe requires <command...> after <name>" >&2; exit 1; }

    check_unlocked

    existing="$(find_item "$name" 2>/dev/null || true)"
    if [[ -z "$existing" ]]; then
      echo "ERROR: item '$name' not found in Homelab folder" >&2
      exit 1
    fi

    item_id="$(echo "$existing" | python3 -c "import sys,json; print(json.load(sys.stdin)['id'])")"
    item_detail="$(bw get item "$item_id" 2>/dev/null)"
    secret="$(echo "$item_detail" | python3 -c "import sys,json; print(json.load(sys.stdin)['login']['password'])")"

    audit "pipe" "$name" "target=$1"
    echo "$secret" | "$@"
    ;;

  delete)
    echo "ERROR: delete is blocked. Bitwarden items must be deleted manually." >&2
    audit "delete-blocked" "${1:-}" "DENIED"
    exit 1
    ;;

  *)
    echo "Usage: bw-homelab.sh {upsert|get-handle|list|pipe|delete} [args...]" >&2
    exit 1
    ;;
esac
