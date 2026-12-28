#!/usr/bin/env bash
# sops-decrypt-guard.sh — PreToolUse Bash guard.
#
# Blocks threads from decrypting secrets via SOPS. Secrets are opaque to
# threads; only the operator may decrypt. Also blocks ansible-vault view/decrypt
# (carried forward from the old credential-opacity-guard).
#
# Blocked:
#   sops -d / --decrypt / exec-env / exec-file  (decrypt operations)
#   SOPS_AGE_KEY= in command args               (inline key exposure)
#   ansible-vault view / decrypt                 (vault plaintext access)
#
# Allowed:
#   sops --set          (encrypt/write — produces ciphertext)
#   sops -e / --encrypt (encrypt)
#   sops filestatus     (metadata only)
#   sops --version      (safe)
#   ansible-vault encrypt_string (produces ciphertext)
#
# Exit protocol:
#   0 + deny JSON  = blocked
#   0 + no output  = no opinion (allow)
#   2              = block (error / fail-closed)
set -euo pipefail
trap 'exit 2' ERR

input="$(cat)"
[[ -z "$input" ]] && exit 2

cmd="$(printf '%s' "$input" | python3 -I -c '
import sys, json
d = json.load(sys.stdin)
if not isinstance(d, dict):
    sys.exit(1)
print(d.get("tool_input", {}).get("command", ""))
' 2>/dev/null)" || exit 2

[[ -z "$cmd" ]] && exit 0

# Strip heredoc bodies to avoid matching on example/commit text
cmd="$(printf '%s' "$cmd" | sed "/<<[[:space:]]*['\"]\\{0,1\\}EOF/,/^EOF/d")"
[[ -z "$cmd" ]] && exit 0

deny() {
    python3 -I -c '
import json, sys
reason = sys.argv[1]
out = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": reason}}
print(json.dumps(out))
' "$1"
    exit 0
}

# --- SOPS_AGE_KEY inline exposure ---
if printf '%s' "$cmd" | grep -qE 'SOPS_AGE_KEY='; then
    deny "SOPS decrypt operations are operator-only. Secrets are opaque to threads. Inline SOPS_AGE_KEY= exposes the private key."
fi

# --- sops decrypt operations ---
if printf '%s' "$cmd" | grep -qE '\bsops\b'; then
    # Block: sops -d / --decrypt
    if printf '%s' "$cmd" | grep -qE '\bsops\b.*(\s-d\b|\s--decrypt\b)'; then
        deny "SOPS decrypt operations are operator-only. Secrets are opaque to threads."
    fi
    # Block: sops exec-env / exec-file
    if printf '%s' "$cmd" | grep -qE '\bsops\b\s+exec-(env|file)\b'; then
        deny "SOPS decrypt operations are operator-only. Secrets are opaque to threads."
    fi
fi

# --- ansible-vault view/decrypt (kept from old hooks) ---
if printf '%s' "$cmd" | grep -qE '\bansible-vault\b'; then
    if printf '%s' "$cmd" | grep -qE '\bansible-vault\b\s+(view|decrypt)\b'; then
        deny "ansible-vault view/decrypt is operator-only. Secrets are opaque to threads. Use ansible-vault encrypt_string to produce ciphertext."
    fi
fi

exit 0
