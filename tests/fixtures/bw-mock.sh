#!/usr/bin/env bash
# Mock Bitwarden CLI for testing bw-homelab.sh
# Driven by MOCK_BW_* env vars. No real vault interaction.
set -euo pipefail

MOCK_STATE_DIR="${MOCK_BW_STATE_DIR:-/tmp/bw-mock-state}"
mkdir -p "$MOCK_STATE_DIR"

MOCK_FOLDER_ID="${MOCK_BW_FOLDER_ID:-folder-abc-123}"

cmd="${1:-}"
shift || true

case "$cmd" in
  status)
    if [[ "${MOCK_BW_LOCKED:-false}" == "true" ]]; then
      echo '{"status":"locked"}'
    else
      echo '{"status":"unlocked"}'
    fi
    ;;

  unlock)
    echo "mock-session-token-$(date +%s)"
    ;;

  list)
    subcmd="${1:-}"
    shift || true
    case "$subcmd" in
      items)
        folder_filter=""
        search_term=""
        while [[ $# -gt 0 ]]; do
          case "$1" in
            --folderid) folder_filter="$2"; shift 2 ;;
            --search)   search_term="$2"; shift 2 ;;
            *)          shift ;;
          esac
        done
        if [[ -f "$MOCK_STATE_DIR/items.json" ]]; then
          cat "$MOCK_STATE_DIR/items.json"
        else
          echo '[]'
        fi
        ;;
      folders)
        printf '[{"id":"%s","name":"Homelab"}]\n' "$MOCK_FOLDER_ID"
        ;;
      *)
        echo '[]'
        ;;
    esac
    ;;

  get)
    subcmd="${1:-}"
    shift || true
    case "$subcmd" in
      item)
        name="$1"
        if [[ -f "$MOCK_STATE_DIR/item-${name}.json" ]]; then
          cat "$MOCK_STATE_DIR/item-${name}.json"
        else
          echo "Not found." >&2
          exit 1
        fi
        ;;
      *)
        echo "Not found." >&2
        exit 1
        ;;
    esac
    ;;

  create)
    input="$(cat)"
    decoded="$(echo "$input" | base64 -d 2>/dev/null || echo "$input")"
    name="$(echo "$decoded" | python3 -c "import sys,json; print(json.load(sys.stdin).get('name','unknown'))" 2>/dev/null || echo "unknown")"
    printf '{"id":"mock-id-%s","name":"%s","folderId":"%s","login":{"username":"","password":"mock-generated-secret-value"}}\n' \
      "$$" "$name" "$MOCK_FOLDER_ID"
    touch "$MOCK_STATE_DIR/created-$name"
    ;;

  edit)
    item_id="${1:-}"
    input="$(cat)"
    printf '{"id":"%s","name":"edited","folderId":"%s","login":{"username":"","password":"mock-updated-secret-value"}}\n' \
      "$item_id" "$MOCK_FOLDER_ID"
    touch "$MOCK_STATE_DIR/edited-$item_id"
    ;;

  encode)
    base64
    ;;

  generate)
    length=32
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --length) length="$2"; shift 2 ;;
        *)        shift ;;
      esac
    done
    python3 -c "import string,random; print(''.join(random.choices(string.ascii_letters+string.digits+'!@#', k=$length)))"
    ;;

  delete)
    echo "DELETE BLOCKED BY MOCK" >&2
    exit 1
    ;;

  *)
    echo "bw-mock: unknown command '$cmd'" >&2
    exit 1
    ;;
esac
