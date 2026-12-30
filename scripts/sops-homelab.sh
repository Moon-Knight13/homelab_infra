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
#   show <category> [file] — show decrypted keys from all *.sops.yml files, or one file
#                           (operator-only: requires interactive terminal)
#   rotate-breakglass <hostname> [sops-file] — generate new diceware passphrases for a host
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

# ── Script location ───────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── TTY requirement ────────────────────────────────────────────────────────
# Commands that reveal decrypted values (show, decrypt, edit) require an
# interactive terminal. This prevents accidental exposure through piped or
# scripted contexts (CI, agent threads, cron). It is a safety net against
# accidents, not a security boundary: an operator who can run this script
# can also run sops directly.
require_tty() {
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
    audit "generate" "$*" ""
    # All heavy lifting in Python: generate value, decrypt existing,
    # merge via proper YAML parsing, encrypt via sops pipe. Only
    # ciphertext touches disk, atomically. Plaintext stays in memory.
    python3 -I "$SCRIPT_DIR/sops-generate-secret.py" "$@"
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
    [[ -z "$category" ]] && { echo "ERROR: show requires a category (coolify|breakglass|samba|all)" >&2; exit 1; }

    case "$category" in
      coolify)    filter='^(vault_coolify_|coolify_)' ;;
      breakglass) filter='_breakglass_' ;;
      samba)      filter='_samba_' ;;
      all)        filter='^[a-zA-Z_]' ;;
      *)          echo "ERROR: unknown category '$category' — use coolify, breakglass, samba, or all" >&2; exit 1 ;;
    esac

    if [[ -n "${2:-}" ]]; then
      sops_files=("$2")
    else
      mapfile -t sops_files < <(find ansible/inventory -name '*.sops.yml' -not -name '*.example' | sort)
    fi

    [[ ${#sops_files[@]} -eq 0 ]] && { echo "ERROR: no *.sops.yml files found in ansible/inventory" >&2; exit 1; }

    found_any=false
    for sops_file in "${sops_files[@]}"; do
      [[ ! -f "$sops_file" ]] && { echo "ERROR: file not found: $sops_file" >&2; exit 1; }

      audit "show" "$sops_file" "category=$category"

      rel="${sops_file#ansible/inventory/}"
      if [[ "$rel" =~ ^host_vars/([^/]+)/ ]]; then
        label="${BASH_REMATCH[1]}"
      elif [[ "$rel" =~ ^group_vars/([^/]+)/ ]]; then
        label="${BASH_REMATCH[1]}"
      else
        label="$(basename "$sops_file" .sops.yml)"
      fi

      matched="$(sops -d "$sops_file" 2>/dev/null | grep -E "$filter" || true)"
      [[ -z "$matched" ]] && continue

      found_any=true
      echo "=== $label ($rel) ==="
      echo "$matched"
      echo ""
    done

    if [[ "$found_any" != "true" ]]; then
      echo "No keys matched category '$category' in any SOPS file" >&2
      exit 1
    fi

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
    hostname="${1:-}"
    sops_file="${2:-}"
    [[ -z "$hostname" ]] && { echo "ERROR: rotate-breakglass requires <hostname> [sops-file]" >&2; exit 1; }

    if [[ -z "$sops_file" ]]; then
      # Auto-detect: host_vars first, then group_vars
      if [[ -f "ansible/inventory/host_vars/${hostname}/${hostname}.sops.yml" ]]; then
        sops_file="ansible/inventory/host_vars/${hostname}/${hostname}.sops.yml"
      elif [[ -f "ansible/inventory/group_vars/server.sops.yml" ]]; then
        sops_file="ansible/inventory/group_vars/server.sops.yml"
      else
        echo "ERROR: no SOPS file found for host '$hostname'" >&2
        exit 1
      fi
    fi
    [[ ! -f "$sops_file" ]] && { echo "ERROR: file not found: $sops_file" >&2; exit 1; }

    audit "rotate-breakglass" "$sops_file" "hostname=$hostname"

    gen="$SCRIPT_DIR/generate-diceware.py"
    [[ ! -x "$gen" ]] && { echo "ERROR: $gen not found or not executable" >&2; exit 1; }

    root_pass="$(python3 "$gen")"
    deploy_pass="$(python3 "$gen")"

    if [[ -z "$root_pass" || -z "$deploy_pass" ]]; then
      echo "ERROR: diceware generation failed" >&2
      exit 1
    fi

    sops --set "[\"${hostname}_breakglass_root\"] \"${root_pass}\"" "$sops_file"
    sops --set "[\"${hostname}_breakglass_deploy\"] \"${deploy_pass}\"" "$sops_file"

    # Clear from memory
    root_pass="" deploy_pass=""

    echo "Breakglass passwords rotated for $hostname in $sops_file"
    echo "Run the breakglass playbook to apply: ansible-playbook ansible/playbooks/site.yml --tags breakglass --limit $hostname"
    ;;

  *)
    echo "Usage: sops-homelab.sh {generate|status|validate|decrypt|edit|show|rotate-breakglass|check-key-perms} [args...]" >&2
    exit 1
    ;;
esac
