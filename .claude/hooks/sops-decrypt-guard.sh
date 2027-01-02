#!/usr/bin/env bash
# sops-decrypt-guard.sh — PreToolUse Bash guard.
#
# Blocks threads from decrypting secrets via SOPS. Secrets are opaque to
# threads; only the operator may decrypt. Also blocks ansible-vault view/decrypt.
#
# Blocked:
#   sops -d / -di / --decrypt / decrypt (subcommand) / exec-env / exec-file
#   Full path (/usr/bin/sops), wrappers (sudo, env, command) — all caught
#   SOPS_AGE_KEY= not in text-search context     (inline key exposure)
#   ansible-vault view / decrypt                 (vault plaintext access)
#
# Allowed:
#   sops --set          (encrypt/write — produces ciphertext)
#   sops -e / --encrypt (encrypt)
#   sops filestatus     (metadata only)
#   sops --version      (safe)
#   ansible-vault encrypt_string (produces ciphertext)
#   Quoted text: grep 'sops -d', echo "ansible-vault decrypt", git -m "..."
#
# Exit protocol:
#   0 + deny JSON  = blocked
#   0 + no output  = no opinion (allow)
#   2              = block (error / fail-closed)
set -euo pipefail
trap 'echo "sops-decrypt-guard: internal error — blocking (fail closed)" >&2; exit 2' ERR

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

# Strip quoted strings so text arguments (grep 'sops -d', echo "decrypt")
# are not matched as actual commands.
cmd_stripped="$(printf '%s' "$cmd" | sed "s/'[^']*'//g; s/\"[^\"]*\"//g")"

# --- SOPS_AGE_KEY inline exposure ---
# Block SOPS_AGE_KEY= unless it follows a text-search/display command
if printf '%s' "$cmd_stripped" | grep -qE 'SOPS_AGE_KEY='; then
    if ! printf '%s' "$cmd_stripped" | grep -qE '\b(grep|egrep|fgrep|echo|printf|git|sed|awk|cat|python[23]?|read|test|\[)\b.*SOPS_AGE_KEY='; then
        deny "SOPS decrypt operations are operator-only. Secrets are opaque to threads. Inline SOPS_AGE_KEY= exposes the private key. For automated decryption in Ansible, use community.sops.load_vars in playbook pre_tasks — see ansible/playbooks/coolify.yml for the pattern. Never create manual sops -d wrapper scripts."
    fi
fi

# --- sops decrypt operations ---
# After quote stripping, \bsops\b matches the command whether invoked bare,
# via full path (/usr/bin/sops), or through wrappers (sudo, env, command, etc.).
# [^;|&]* scopes the flag check to the same command segment.
if printf '%s' "$cmd_stripped" | grep -qE '\bsops\b'; then
    SOPS_DENY="SOPS decrypt operations are operator-only. Secrets are opaque to threads. For automated decryption in Ansible, use community.sops.load_vars in playbook pre_tasks — see ansible/playbooks/coolify.yml for the pattern. Never create manual sops -d wrapper scripts."
    # -d flag, possibly combined (-di, -id)
    if printf '%s' "$cmd_stripped" | grep -qE '\bsops\b[^;|&]*\s-[a-z]*d'; then
        deny "$SOPS_DENY"
    fi
    # --decrypt long flag
    if printf '%s' "$cmd_stripped" | grep -qE '\bsops\b[^;|&]*\s--decrypt\b'; then
        deny "$SOPS_DENY"
    fi
    # decrypt subcommand (sops v3.9+)
    if printf '%s' "$cmd_stripped" | grep -qE '\bsops\b[^;|&]*\s+decrypt(\s|$)'; then
        deny "$SOPS_DENY"
    fi
    # exec-env / exec-file
    if printf '%s' "$cmd_stripped" | grep -qE '\bsops\b[^;|&]*\s+exec-(env|file)\b'; then
        deny "$SOPS_DENY"
    fi
fi

# --- ansible-vault view/decrypt ---
if printf '%s' "$cmd_stripped" | grep -qE '\bansible-vault\b'; then
    if printf '%s' "$cmd_stripped" | grep -qE '\bansible-vault\b[^;|&]*\s+(view|decrypt)\b'; then
        deny "ansible-vault view/decrypt is operator-only. Secrets are opaque to threads. Use ansible-vault encrypt_string to produce ciphertext. For secrets in playbooks, use community.sops.load_vars in pre_tasks — see ansible/playbooks/coolify.yml for the pattern."
    fi
fi

exit 0
