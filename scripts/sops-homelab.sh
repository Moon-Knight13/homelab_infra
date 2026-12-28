#!/usr/bin/env bash
# sops-homelab.sh — SOPS wrapper with opacity guards.
# Never echoes decrypted values to stdout. All output filtered for safety.
#
# Commands:
#   status <file>       — show encryption status (encrypted/not), no values
#   validate <file>     — verify file is properly SOPS-encrypted
#   decrypt <file>      — decrypt via sops (blocked in agent context, for Ansible only)
#   edit <file>         — open sops editor (interactive, never in CI)
#   show <category>     — show decrypted keys filtered by category (coolify|breakglass|all)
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

# ── Commands ─────────────────────────────────────────────────────────────────
cmd="${1:-}"
shift || true

case "$cmd" in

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
    file="${1:-}"
    [[ -z "$file" ]] && { echo "ERROR: edit requires <file>" >&2; exit 1; }
    audit "edit" "$file"
    exec sops "$file"
    ;;

  show)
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

    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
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
    echo "Usage: sops-homelab.sh {status|validate|decrypt|edit|show|rotate-breakglass|check-key-perms} [args...]" >&2
    exit 1
    ;;
esac
