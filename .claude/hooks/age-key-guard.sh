#!/usr/bin/env bash
# age-key-guard.sh — PreToolUse Bash+Read guard.
#
# Blocks threads from reading age private keys and ansible vault files.
# The age private key and vault plaintext are opaque to threads.
#
# Blocked (Bash: cat/head/tail/less/strings/xxd/od/file on these paths; Read: file_path match):
#   *keys.txt in sops/age paths
#   *age-key*
#   *AGE-SECRET-KEY*
#   *vault.yml (ansible vault files)
#
# Allowed:
#   .sops.yaml (contains public key only — safe)
#   Non-vault .yml files
#   ls/find on sops directories (listing, not reading keys)
#
# Exit protocol:
#   0 + deny JSON  = blocked
#   0 + no output  = no opinion (allow)
#   2              = block (error / fail-closed)
set -euo pipefail
trap 'exit 2' ERR

input="$(cat)"
[[ -z "$input" ]] && exit 2

_tmpfile="$(mktemp)"
trap 'rm -f "$_tmpfile"; exit 2' ERR

printf '%s' "$input" | python3 -I -c '
import sys, json
d = json.load(sys.stdin)
if not isinstance(d, dict):
    sys.exit(1)
ti = d.get("tool_input", {})
if isinstance(ti, str):
    ti = {}
# Write null-delimited: tool_name\0command\0file_path\0
sys.stdout.write(d.get("tool_name", "") + "\0")
sys.stdout.write(ti.get("command", "") + "\0")
sys.stdout.write(ti.get("file_path", "") + "\0")
' > "$_tmpfile" 2>/dev/null || { rm -f "$_tmpfile"; exit 2; }

{
    IFS= read -r -d '' TOOL_NAME || true
    IFS= read -r -d '' CMD || true
    IFS= read -r -d '' FILE_PATH || true
} < "$_tmpfile"
rm -f "$_tmpfile"

deny() {
    python3 -I -c '
import json, sys
reason = sys.argv[1]
out = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": reason}}
print(json.dumps(out))
' "$1"
    exit 0
}

is_blocked_path() {
    local path="$1"
    # Allow .sops.yaml explicitly (public key only)
    if printf '%s' "$path" | grep -qE '(^|/)\.sops\.ya?ml$'; then
        return 1
    fi
    # Block: keys.txt in sops/age directory trees
    if printf '%s' "$path" | grep -qiE '(sops|age)/.*keys\.txt'; then
        return 0
    fi
    # Block: age-key in filename
    if printf '%s' "$path" | grep -qiE 'age-key'; then
        return 0
    fi
    # Block: AGE-SECRET-KEY in path
    if printf '%s' "$path" | grep -qiE 'AGE-SECRET-KEY'; then
        return 0
    fi
    # Block: vault.yml files (ansible vault)
    if printf '%s' "$path" | grep -qE '(^|/)vault\.yml$'; then
        return 0
    fi
    return 1
}

# Strip heredoc bodies to avoid matching on example/commit text
if [[ -n "$CMD" ]]; then
    CMD="$(printf '%s' "$CMD" | sed "/<<[[:space:]]*['\"]\\{0,1\\}EOF/,/^EOF/d")"
fi

# --- Read tool: check file_path directly ---
if [[ "$TOOL_NAME" == "Read" && -n "$FILE_PATH" ]]; then
    if is_blocked_path "$FILE_PATH"; then
        deny "age private key is operator-only. Never accessible to threads."
    fi
    exit 0
fi

# --- Bash tool: check for cat/head/tail/less on blocked paths ---
if [[ "$TOOL_NAME" == "Bash" && -n "$CMD" ]]; then
    if printf '%s' "$CMD" | grep -qE '\b(cat|head|tail|less|strings|xxd|od)\b'; then
        args="$(printf '%s' "$CMD" | grep -oE '\b(cat|head|tail|less|strings|xxd|od)\b\s+.*' | sed -E 's/^(cat|head|tail|less|strings|xxd|od)\s+//')"
        while IFS= read -r token; do
            [[ -z "$token" ]] && continue
            [[ "$token" == -* ]] && continue
            if is_blocked_path "$token"; then
                deny "age private key is operator-only. Never accessible to threads."
            fi
        done <<< "$(printf '%s' "$args" | tr ' ' '\n')"
    fi
fi

# --- Bash tool: check for 'file -f' on blocked paths ---
if [[ "$TOOL_NAME" == "Bash" && -n "$CMD" ]]; then
    if printf '%s' "$CMD" | grep -qE '\bfile\b\s+-f\b'; then
        args="$(printf '%s' "$CMD" | grep -oE '\bfile\b\s+-f\s+.*' | sed -E 's/^file\s+-f\s+//')"
        while IFS= read -r token; do
            [[ -z "$token" ]] && continue
            [[ "$token" == -* ]] && continue
            if is_blocked_path "$token"; then
                deny "age private key is operator-only. Never accessible to threads."
            fi
        done <<< "$(printf '%s' "$args" | tr ' ' '\n')"
    fi
fi

# --- Bash tool: check for python3 open() on blocked paths ---
if [[ "$TOOL_NAME" == "Bash" && -n "$CMD" ]]; then
    if printf '%s' "$CMD" | grep -qE 'python3?\s+-c\s.*open\('; then
        for path_pattern in "keys.txt" "age-key" "AGE-SECRET-KEY" "vault.yml"; do
            if printf '%s' "$CMD" | grep -q "$path_pattern"; then
                deny "age private key is operator-only. Never accessible to threads."
            fi
        done
    fi
fi

exit 0
