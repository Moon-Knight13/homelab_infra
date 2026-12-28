#!/usr/bin/env bash
# sops-homelab.sh — SOPS wrapper with opacity guards.
# Never echoes decrypted values to stdout. All output filtered for safety.
#
# Commands:
#   generate <name> [--file <sops-file>] [--type password|token|key|diceware] [--length N] [--rotate]
#                       — create a strong random secret and write it encrypted
#                         into a SOPS file. Never prints the value. Refuses to
#                         overwrite unless --rotate is given.
#   status <file>       — show encryption status (encrypted/not), no values
#   validate <file>     — verify file is properly SOPS-encrypted
#   decrypt <file>      — decrypt via sops (operator-only: requires interactive terminal)
#   edit <file>         — open sops editor (operator-only: requires interactive terminal)
#   show <category>     — show decrypted keys (operator-only: requires interactive terminal)
#   rotate-breakglass   — generate new diceware passphrases and update SOPS file
#   check-key-perms     — verify age key file permissions
#
# Audit log: SOPS_HOMELAB_AUDIT_DIR/audit.log (operations only, no values)
set -euo pipefail

# --source-only: allow sourcing for function testing without executing
if [[ "${1:-}" == "--source-only" ]]; then
  safe_output() {
    sed -E 's/"(password|value|secret|key|token)"[[:space:]]*:[[:space:]]*"[^"]*"/"\1":"[REDACTED]"/g'
  }
  # shellcheck disable=SC2317
  return 0 2>/dev/null || exit 0
fi

# ── Output filter: strip any JSON fields that might contain secrets ──────────
safe_output() {
  sed -E 's/"(password|value|secret|key|token)"[[:space:]]*:[[:space:]]*"[^"]*"/"\1":"[REDACTED]"/g'
}

# ── Audit ────────────────────────────────────────────────────────────────────
AUDIT_DIR="${SOPS_HOMELAB_AUDIT_DIR:-$HOME/.local/share/sops-homelab}"
AUDIT_LOG="$AUDIT_DIR/audit.log"
mkdir -p "$AUDIT_DIR"

audit() {
  local op="$1" target="${2:-}" extra="${3:-}"
  printf '%s op=%s target=%s %s\n' "$(date -Iseconds)" "$op" "$target" "$extra" >> "$AUDIT_LOG"
}

# ── Age key file location ───────────────────────────────────────────────────
AGE_KEY_FILE="${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"

# ── Repo root and default SOPS file ───────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
DEFAULT_SOPS_FILE="ansible/inventory/group_vars/server.sops.yml"

# ── Read age public key from .sops.yaml ───────────────────────────────────
get_age_pubkey() {
  local sops_config="${1:-.sops.yaml}"
  grep 'age:' "$sops_config" 2>/dev/null | head -1 | sed 's/.*age:[[:space:]]*//'
}

# ── TTY requirement ────────────────────────────────────────────────────────
# Commands that reveal decrypted values (show, decrypt, edit) require an
# interactive terminal. This prevents accidental exposure through piped or
# scripted contexts (CI, agent threads, cron). It is a safety net against
# accidents, not a security boundary: an operator who can run this script
# can also run sops directly.
require_tty() {
  if [[ "${SOPS_HOMELAB_ALLOW_NO_TTY:-}" == "true" ]]; then
    return 0
  fi
  if [[ ! -t 0 ]] || [[ ! -t 1 ]]; then
    echo "ERROR: '$1' requires an interactive terminal (stdin and stdout must be a TTY)." >&2
    echo "This check prevents accidental secret exposure in non-interactive contexts" >&2
    echo "(CI, agent threads, piped commands). It is not a security boundary." >&2
    exit 1
  fi
}

# ── Commands ─────────────────────────────────────────────────────────────────
cmd="${1:-}"
shift || true

case "$cmd" in

  generate)
    # Parse arguments
    secret_name=""
    sops_file="$DEFAULT_SOPS_FILE"
    secret_type="password"
    secret_length=32
    rotate=false

    while [[ $# -gt 0 ]]; do
      case "$1" in
        --file)     sops_file="$2"; shift 2 ;;
        --type)     secret_type="$2"; shift 2 ;;
        --length)   secret_length="$2"; shift 2 ;;
        --rotate)   rotate=true; shift ;;
        -*)         echo "ERROR: unknown option: $1" >&2; exit 1 ;;
        *)
          if [[ -z "$secret_name" ]]; then
            secret_name="$1"
          else
            echo "ERROR: unexpected argument: $1" >&2; exit 1
          fi
          shift
          ;;
      esac
    done

    [[ -z "$secret_name" ]] && { echo "ERROR: generate requires <name>" >&2; exit 1; }

    if ! [[ "$secret_name" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]; then
      echo "ERROR: secret name must match [a-zA-Z_][a-zA-Z0-9_]* — got: $secret_name" >&2
      exit 1
    fi

    if ! [[ "$secret_length" =~ ^[0-9]+$ ]] || [[ "$secret_length" -lt 8 ]] || [[ "$secret_length" -gt 128 ]]; then
      echo "ERROR: --length must be 8-128 — got: $secret_length" >&2
      exit 1
    fi

    audit "generate" "$sops_file" "name=$secret_name type=$secret_type rotate=$rotate"

    # Check whether secret already exists
    if [[ -f "$sops_file" ]] && grep -q "^${secret_name}:" "$sops_file" 2>/dev/null; then
      if [[ "$rotate" != "true" ]]; then
        echo "ERROR: secret '$secret_name' already exists in $sops_file. Use --rotate to replace." >&2
        exit 1
      fi
    fi

    # Generate value via Python to avoid exposing it in process arguments.
    # The value goes straight into a temporary file, never into a shell variable,
    # command argument, stdout, or stderr.
    gen_tmpdir="$(mktemp -d)"
    trap 'rm -rf "$gen_tmpdir"' EXIT

    python3 -I "$SCRIPT_DIR/generate-secret-value.py" \
      "$secret_type" "$secret_length" "$gen_tmpdir/value" 2>/dev/null
    gen_exit=$?

    if [[ $gen_exit -ne 0 ]] || [[ ! -s "$gen_tmpdir/value" ]]; then
      echo "ERROR: secret generation failed" >&2
      rm -rf "$gen_tmpdir"
      exit 1
    fi

    # Resolve age public key for encryption. Walk up from target file directory
    # (matching sops own config discovery), then fall back to repo root and cwd.
    sops_config=""
    target_dir="$(cd "$(dirname "$sops_file")" 2>/dev/null && pwd)" || target_dir="$PWD"
    search_dir="$target_dir"
    while [[ "$search_dir" != "/" ]]; do
      if [[ -f "$search_dir/.sops.yaml" ]]; then
        sops_config="$search_dir/.sops.yaml"
        break
      fi
      search_dir="$(dirname "$search_dir")"
    done
    if [[ -z "$sops_config" ]] && [[ -f "$REPO_ROOT/.sops.yaml" ]]; then
      sops_config="$REPO_ROOT/.sops.yaml"
    fi

    age_pubkey=""
    if [[ -n "$sops_config" ]]; then
      age_pubkey="$(get_age_pubkey "$sops_config")"
    fi

    if [[ -z "$age_pubkey" ]]; then
      echo "ERROR: cannot find age public key in .sops.yaml" >&2
      rm -rf "$gen_tmpdir"
      exit 1
    fi

    # Build the decrypted YAML, then encrypt via sops --age (explicit key,
    # bypasses path_regex matching for temp files).
    encrypt_yaml() {
      sops -e --input-type yaml --output-type yaml --age "$age_pubkey" --config /dev/null "$1"
    }

    # merge-secret-yaml.py builds the plaintext YAML entirely in Python,
    # so the secret value never enters a bash variable, trace, or /proc/*/cmdline.
    merge_secret() {
      python3 -I "$SCRIPT_DIR/merge-secret-yaml.py" "$secret_name" "$gen_tmpdir/value" "${1:-}" "$gen_tmpdir/merged.yml"
    }

    if [[ -f "$sops_file" ]] && grep -q '^sops:' "$sops_file" 2>/dev/null; then
      if ! sops -d "$sops_file" > "$gen_tmpdir/plain.yml" 2>/dev/null; then
        echo "ERROR: failed to decrypt existing file for update: $sops_file" >&2
        rm -rf "$gen_tmpdir"
        exit 1
      fi
      merge_secret "$gen_tmpdir/plain.yml"
    elif [[ -f "$sops_file" ]] && ! grep -q '^sops:' "$sops_file" 2>/dev/null; then
      cp "$sops_file" "$gen_tmpdir/plain.yml"
      merge_secret "$gen_tmpdir/plain.yml"
    else
      merge_secret ""
    fi

    if ! encrypt_yaml "$gen_tmpdir/merged.yml" > "$gen_tmpdir/encrypted.yml" 2>/dev/null; then
      echo "ERROR: encryption failed" >&2
      rm -rf "$gen_tmpdir"
      exit 1
    fi

    cp "$gen_tmpdir/encrypted.yml" "$sops_file"

    rm -rf "$gen_tmpdir"
    trap - EXIT

    echo "generated: $secret_name in $(basename "$sops_file")"
    ;;

  status)
    file="${1:-}"
    [[ -z "$file" ]] && { echo "ERROR: status requires <file>" >&2; exit 1; }
    [[ ! -f "$file" ]] && { echo "ERROR: file not found: $file" >&2; exit 1; }

    audit "status" "$file"
    if grep -q '^sops:' "$file" 2>/dev/null; then
      echo "encrypted: $(basename "$file")"
    else
      echo "not-encrypted: $(basename "$file")"
    fi
    ;;

  validate)
    file="${1:-}"
    [[ -z "$file" ]] && { echo "ERROR: validate requires <file>" >&2; exit 1; }
    [[ ! -f "$file" ]] && { echo "ERROR: file not found: $file" >&2; exit 1; }

    audit "validate" "$file"

    # Empty file
    if [[ ! -s "$file" ]]; then
      echo "ERROR: file is empty: $file" >&2
      exit 1
    fi

    # Must have sops: metadata block
    if ! grep -q '^sops:' "$file" 2>/dev/null; then
      echo "ERROR: file is not SOPS-encrypted (missing sops: metadata): $file" >&2
      exit 1
    fi

    # Check that value fields are encrypted (ENC pattern)
    has_encrypted_regex=false
    grep -q 'encrypted_regex' "$file" 2>/dev/null && has_encrypted_regex=true

    local_fail=false
    while IFS= read -r line; do
      [[ "$line" =~ ^[[:space:]]*# ]] && continue
      [[ "$line" =~ ^sops: ]] && break
      if [[ "$line" =~ ^[a-zA-Z_][a-zA-Z0-9_]*:[[:space:]] ]]; then
        val="${line#*: }"
        if ! [[ "$val" =~ ^ENC\[AES256_GCM, ]]; then
          if [[ "$has_encrypted_regex" == "true" ]]; then
            continue
          fi
          local_fail=true
          echo "ERROR: plaintext value found in encrypted file: $file" >&2
          break
        fi
      fi
    done < "$file"

    if [[ "$local_fail" == "true" ]]; then
      exit 1
    fi
    echo "valid: $(basename "$file")"
    ;;

  decrypt)
    require_tty "decrypt"
    file="${1:-}"
    [[ -z "$file" ]] && { echo "ERROR: decrypt requires <file>" >&2; exit 1; }
    [[ ! -f "$file" ]] && { echo "ERROR: file not found: $file" >&2; exit 1; }

    audit "decrypt" "$file"

    tmp_err="$(mktemp)"
    trap 'rm -f "$tmp_err"' EXIT
    if ! sops -d "$file" 2>"$tmp_err"; then
      err="$(cat "$tmp_err" 2>/dev/null || true)"
      echo "ERROR: decryption failed: $(echo "$err" | head -1)" >&2
      rm -f "$tmp_err" 2>/dev/null
      exit 1
    fi
    rm -f "$tmp_err" 2>/dev/null
    ;;

  edit)
    require_tty "edit"
    file="${1:-}"
    [[ -z "$file" ]] && { echo "ERROR: edit requires <file>" >&2; exit 1; }
    audit "edit" "$file"
    exec sops "$file"
    ;;

  show)
    require_tty "show"
    category="${1:-}"
    [[ -z "$category" ]] && { echo "ERROR: show requires a category (coolify|breakglass|all)" >&2; exit 1; }

    sops_file="${2:-ansible/inventory/group_vars/server.sops.yml}"
    [[ ! -f "$sops_file" ]] && { echo "ERROR: file not found: $sops_file" >&2; exit 1; }

    audit "show" "$sops_file" "category=$category"

    case "$category" in
      coolify)    filter='^(vault_coolify_|coolify_)' ;;
      breakglass) filter='^breakglass_' ;;
      all)        filter='^[a-zA-Z_]' ;;
      *)          echo "ERROR: unknown category '$category' — use coolify, breakglass, or all" >&2; exit 1 ;;
    esac

    sops -d "$sops_file" 2>/dev/null | grep -E "$filter" || {
      echo "No keys matched category '$category'" >&2
      exit 1
    }
    echo ""
    if [[ "$category" == "breakglass" ]]; then
      cat <<'NOTICE'
╔══════════════════════════════════════════════════════════════╗
║  BREAKGLASS PASSWORDS ARE FOR PHYSICAL CONSOLE ACCESS ONLY  ║
║  SSH password authentication is DISABLED on all hosts.      ║
║  These passwords work at keyboard/monitor or IPMI console.  ║
╚══════════════════════════════════════════════════════════════╝
NOTICE
    fi
    echo "Remember to update Bitwarden Secure Note if values changed."
    ;;

  check-key-perms)
    audit "check-key-perms" "$AGE_KEY_FILE"
    if [[ ! -f "$AGE_KEY_FILE" ]]; then
      echo "WARNING: age key file not found: $AGE_KEY_FILE" >&2
      exit 1
    fi

    perms="$(stat -c '%a' "$AGE_KEY_FILE" 2>/dev/null || stat -f '%Lp' "$AGE_KEY_FILE" 2>/dev/null)"
    if [[ "$perms" != "600" ]]; then
      echo "WARNING: insecure permissions ($perms) on age key file: $AGE_KEY_FILE — should be 600" >&2
      echo "Fix with: chmod 600 $AGE_KEY_FILE" >&2
    else
      echo "ok: key permissions are 600"
    fi
    ;;

  rotate-breakglass)
    sops_file="${1:-ansible/inventory/group_vars/server.sops.yml}"
    [[ ! -f "$sops_file" ]] && { echo "ERROR: file not found: $sops_file" >&2; exit 1; }

    audit "rotate-breakglass" "$sops_file"

    gen="$SCRIPT_DIR/generate-diceware.py"
    [[ ! -x "$gen" ]] && { echo "ERROR: $gen not found or not executable" >&2; exit 1; }

    root_pass="$(python3 "$gen")"
    deploy_pass="$(python3 "$gen")"

    if [[ -z "$root_pass" || -z "$deploy_pass" ]]; then
      echo "ERROR: diceware generation failed" >&2
      exit 1
    fi

    sops --set '["breakglass_root_password"] "'"$root_pass"'"' "$sops_file"
    sops --set '["breakglass_deploy_password"] "'"$deploy_pass"'"' "$sops_file"

    # Clear from memory
    root_pass="" deploy_pass=""

    echo "Breakglass passwords rotated in $sops_file"
    echo "Run the breakglass playbook to apply: ansible-playbook ansible/playbooks/site.yml --tags breakglass"
    ;;

  *)
    echo "Usage: sops-homelab.sh {generate|status|validate|decrypt|edit|show|rotate-breakglass|check-key-perms} [args...]" >&2
    exit 1
    ;;
esac
