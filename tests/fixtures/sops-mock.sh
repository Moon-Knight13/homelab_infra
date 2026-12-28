#!/usr/bin/env bash
# Mock sops CLI for testing sops-homelab.sh and related scripts.
# Driven by MOCK_SOPS_* env vars. No real encryption.
set -euo pipefail

MOCK_STATE_DIR="${MOCK_SOPS_STATE_DIR:-/tmp/sops-mock-state}"
mkdir -p "$MOCK_STATE_DIR"

# Record every invocation for test inspection
echo "sops $*" >> "$MOCK_STATE_DIR/calls.log"

# Parse flags
action=""
input_file=""
output_file=""
key_flag=""
set_path=""
set_value=""
remaining_args=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -d|--decrypt)       action="decrypt"; shift ;;
    -e|--encrypt)       action="encrypt"; shift ;;
    --set)              action="set"; set_path="$2"; shift 2 ;;
    filestatus)         action="filestatus"; shift ;;
    exec-env)           action="exec-env"; shift ;;
    --output)           output_file="$2"; shift 2 ;;
    --age)              key_flag="$2"; shift 2 ;;
    --input-type)       shift 2 ;;
    --output-type)      shift 2 ;;
    -i|--in-place)      shift ;;
    -*)                 shift ;;
    *)                  remaining_args+=("$1"); shift ;;
  esac
done

input_file="${remaining_args[0]:-}"

case "$action" in
  decrypt)
    if [[ "${MOCK_SOPS_WRONG_KEY:-false}" == "true" ]]; then
      echo "Failed to get the data key required to decrypt the SOPS file." >&2
      echo "Could not decrypt the data key with any of the master keys." >&2
      exit 128
    fi
    if [[ -n "$input_file" && -f "$input_file" ]]; then
      if grep -q 'sops:' "$input_file" 2>/dev/null; then
        if [[ "${MOCK_SOPS_CORRUPTED:-false}" == "true" ]]; then
          echo "Error decrypting: cipher: message authentication failed" >&2
          exit 1
        fi
        # Return mock decrypted content
        cat "$MOCK_STATE_DIR/decrypted-content.yml" 2>/dev/null || \
          printf 'db_password: "decrypted-mock-value"\napi_key: "decrypted-mock-key"\n'
      else
        echo "Error: file has not been encrypted" >&2
        exit 1
      fi
    else
      echo "Error: cannot open file: ${input_file:-<none>}" >&2
      exit 1
    fi
    ;;

  encrypt)
    if [[ -n "$input_file" && -f "$input_file" ]]; then
      # Produce mock encrypted output
      printf 'db_password: ENC[AES256_GCM,data:mockencrypted==,iv:abc123,tag:def456,type:str]\n'
      printf 'api_key: ENC[AES256_GCM,data:mockencryptedkey==,iv:ghi789,tag:jkl012,type:str]\n'
      printf 'sops:\n'
      printf '    age:\n'
      printf '        - recipient: age1mockpublickey\n'
      printf '          enc: |\n'
      printf '            -----BEGIN AGE ENCRYPTED FILE-----\n'
      printf '            mockdata\n'
      printf '            -----END AGE ENCRYPTED FILE-----\n'
      printf '    lastmodified: "2026-12-28T00:00:00Z"\n'
      printf '    mac: ENC[AES256_GCM,data:mockmac==,iv:mno345,tag:pqr678,type:str]\n'
      printf '    version: 3.11.0\n'
    else
      echo "Error: cannot open file: ${input_file:-<none>}" >&2
      exit 1
    fi
    ;;

  set)
    echo "Set value at path $set_path" >> "$MOCK_STATE_DIR/calls.log"
    echo "ok"
    ;;

  filestatus)
    if [[ -n "$input_file" && -f "$input_file" ]]; then
      if grep -q 'sops:' "$input_file" 2>/dev/null; then
        echo '{"encrypted": true}'
      else
        echo '{"encrypted": false}'
      fi
    else
      echo "Error: cannot open file: ${input_file:-<none>}" >&2
      exit 1
    fi
    ;;

  exec-env)
    echo "MOCK_SECRET=decrypted-value"
    eval "${remaining_args[*]:-echo exec-env-ran}" 2>/dev/null || true
    ;;

  "")
    # No action flag — sops expects a file to edit in-place (interactive)
    if [[ -n "$input_file" ]]; then
      echo "mock: would open editor for $input_file" >&2
    else
      echo "Usage: sops [options] <file>" >&2
      exit 1
    fi
    ;;
esac
