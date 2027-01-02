#!/usr/bin/env bash
# Tests for .claude/hooks/sops-decrypt-guard.sh — the PreToolUse hook that
# blocks SOPS decrypt operations and inline key exposure.
#
# Feeds hook-shaped JSON on stdin. Never runs sops, never touches real keys.
#
# Usage: bash scripts/tests/test-sops-decrypt-guard.sh [path-to-guard]
# Exit: 0 all pass, 1 otherwise.
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
GUARD="${1:-$REPO/.claude/hooks/sops-decrypt-guard.sh}"

[[ -f "$GUARD" ]] || { echo "FATAL: guard not found: $GUARD"; exit 1; }

pass=0
fail=0

ok()  { echo "PASS [$1] $2"; pass=$((pass + 1)); }
bad() { echo "FAIL [$1] $2: $3"; fail=$((fail + 1)); }

# Build hook JSON from a command string
hook_json() {
    python3 -I -c '
import json, sys
print(json.dumps({"tool_input": {"command": sys.argv[1]}}))
' "$1"
}

# Run guard, capture exit code and stdout
run_guard() {
    local cmd="$1"
    local json out rc
    json="$(hook_json "$cmd")"
    out="$(printf '%s' "$json" | bash "$GUARD" 2>/dev/null)" && rc=$? || rc=$?
    echo "$rc|$out"
}

# Assert: command is BLOCKED (exit 0 + deny JSON, or exit 2)
assert_blocked() {
    local num="$1" label="$2" cmd="$3"
    local result rc out
    result="$(run_guard "$cmd")"
    rc="${result%%|*}"
    out="${result#*|}"
    if [[ "$rc" -eq 2 ]]; then
        ok "$num" "$label"
        return
    fi
    if [[ "$rc" -eq 0 ]] && echo "$out" | grep -q '"deny"'; then
        ok "$num" "$label"
        return
    fi
    bad "$num" "$label" "rc=$rc out=$out"
}

# Assert: command is ALLOWED (exit 0 + no deny JSON)
assert_allowed() {
    local num="$1" label="$2" cmd="$3"
    local result rc out
    result="$(run_guard "$cmd")"
    rc="${result%%|*}"
    out="${result#*|}"
    if [[ "$rc" -eq 0 ]] && ! echo "$out" | grep -q '"deny"'; then
        ok "$num" "$label"
        return
    fi
    bad "$num" "$label" "rc=$rc out=$out"
}

echo "=== sops-decrypt-guard hook tests ==="
echo "Guard: $GUARD"
echo ""

# ═══════════════════════════════════════════════════════════════════════════════
# BLOCKED: decrypt flag variants
# ═══════════════════════════════════════════════════════════════════════════════
assert_blocked  1 "sops -d" \
    "sops -d secrets.sops.yml"

assert_blocked  2 "sops --decrypt" \
    "sops --decrypt secrets.sops.yml"

assert_blocked  3 "sops decrypt subcommand (v3.9+)" \
    "sops decrypt secrets.sops.yml"

assert_blocked  4 "sops -di (decrypt in-place)" \
    "sops -di secrets.sops.yml"

assert_blocked  5 "sops -id (combined, d not first)" \
    "sops -id secrets.sops.yml"

# ═══════════════════════════════════════════════════════════════════════════════
# BLOCKED: exec-env / exec-file
# ═══════════════════════════════════════════════════════════════════════════════
assert_blocked  6 "sops exec-env" \
    "sops exec-env secrets.sops.yml -- env"

assert_blocked  7 "sops exec-file" \
    "sops exec-file secrets.sops.yml /tmp/script.sh"

# ═══════════════════════════════════════════════════════════════════════════════
# BLOCKED: global flags before subcommand
# ═══════════════════════════════════════════════════════════════════════════════
assert_blocked  8 "global --config before decrypt" \
    "sops --config .sops.yaml decrypt secrets.sops.yml"

assert_blocked  9 "global --input-type before -d" \
    "sops --input-type yaml -d secrets.sops.yml"

# ═══════════════════════════════════════════════════════════════════════════════
# BLOCKED: wrappers (sudo, env, command)
# ═══════════════════════════════════════════════════════════════════════════════
assert_blocked 10 "sudo sops -d" \
    "sudo sops -d secrets.sops.yml"

assert_blocked 11 "env sops -d" \
    "env sops -d secrets.sops.yml"

assert_blocked 12 "command sops --decrypt" \
    "command sops --decrypt secrets.sops.yml"

# ═══════════════════════════════════════════════════════════════════════════════
# BLOCKED: full path to sops
# ═══════════════════════════════════════════════════════════════════════════════
assert_blocked 13 "/usr/bin/sops -d" \
    "/usr/bin/sops -d secrets.sops.yml"

assert_blocked 14 "/usr/local/bin/sops decrypt" \
    "/usr/local/bin/sops decrypt secrets.sops.yml"

# ═══════════════════════════════════════════════════════════════════════════════
# BLOCKED: chained commands containing decrypt
# ═══════════════════════════════════════════════════════════════════════════════
assert_blocked 15 "sops -d piped" \
    "sops -d secrets.sops.yml | cat"

assert_blocked 16 "echo hello && sops decrypt" \
    "echo hello && sops decrypt secrets.sops.yml"

assert_blocked 17 "ls; sops -d" \
    "ls; sops -d secrets.sops.yml"

# ═══════════════════════════════════════════════════════════════════════════════
# BLOCKED: inline SOPS_AGE_KEY
# ═══════════════════════════════════════════════════════════════════════════════
assert_blocked 18 "SOPS_AGE_KEY= before sops" \
    "SOPS_AGE_KEY=AGE-SECRET-KEY-abc sops -d file.yml"

assert_blocked 19 "export SOPS_AGE_KEY=" \
    "export SOPS_AGE_KEY=AGE-SECRET-KEY-abc"

# ═══════════════════════════════════════════════════════════════════════════════
# BLOCKED: ansible-vault view/decrypt
# ═══════════════════════════════════════════════════════════════════════════════
assert_blocked 20 "ansible-vault decrypt" \
    "ansible-vault decrypt secrets.yml"

assert_blocked 21 "ansible-vault view" \
    "ansible-vault view secrets.yml"

# ═══════════════════════════════════════════════════════════════════════════════
# ALLOWED: safe sops operations
# ═══════════════════════════════════════════════════════════════════════════════
assert_allowed 22 "sops --set" \
    'sops --set '\''["key"] "value"'\'' secrets.sops.yml'

assert_allowed 23 "sops set subcommand" \
    "sops set secrets.sops.yml '[\"key\"]' '\"value\"'"

assert_allowed 24 "sops -e (encrypt)" \
    "sops -e secrets.yml > secrets.sops.yml"

assert_allowed 25 "sops --encrypt" \
    "sops --encrypt secrets.yml"

assert_allowed 26 "sops encrypt subcommand" \
    "sops encrypt secrets.yml"

assert_allowed 27 "sops filestatus" \
    "sops filestatus secrets.sops.yml"

assert_allowed 28 "sops --version" \
    "sops --version"

assert_allowed 29 "sops updatekeys" \
    "sops updatekeys secrets.sops.yml"

# ═══════════════════════════════════════════════════════════════════════════════
# ALLOWED: text that mentions sops (not actual commands)
# ═══════════════════════════════════════════════════════════════════════════════
assert_allowed 30 "git commit mentioning sops" \
    'git commit -m "fix: update sops decrypt guard for v3.9 subcommand"'

assert_allowed 31 "echo mentioning sops -d" \
    'echo "sops -d is blocked by the guard"'

assert_allowed 32 "grep for sops decrypt pattern" \
    "grep 'sops -d' scripts/tests/*.sh"

assert_allowed 33 "grep for SOPS_AGE_KEY" \
    "grep SOPS_AGE_KEY= .claude/hooks/sops-decrypt-guard.sh"

# ═══════════════════════════════════════════════════════════════════════════════
# ALLOWED: ansible-vault safe operations
# ═══════════════════════════════════════════════════════════════════════════════
assert_allowed 34 "ansible-vault encrypt_string" \
    "ansible-vault encrypt_string 'secret' --name 'my_var'"

# ═══════════════════════════════════════════════════════════════════════════════
# EDGE: empty / malformed input
# ═══════════════════════════════════════════════════════════════════════════════

# Test 35: empty stdin should fail-closed (exit 2)
result_35="$(echo -n "" | bash "$GUARD" 2>/dev/null; echo $?)"
if [[ "$result_35" == "2" ]]; then
    ok 35 "empty stdin = fail-closed (exit 2)"
else
    bad 35 "empty stdin = fail-closed" "exit $result_35, expected 2"
fi

# Test 36: malformed JSON should fail-closed (exit 2)
result_36="$(echo "not json" | bash "$GUARD" 2>/dev/null; echo $?)"
if [[ "$result_36" == "2" ]]; then
    ok 36 "malformed JSON = fail-closed (exit 2)"
else
    bad 36 "malformed JSON = fail-closed" "exit $result_36, expected 2"
fi

# Test 37: no command field = allow (no opinion)
result_37_out="$(echo '{"tool_input": {"file_path": "/tmp/foo"}}' | bash "$GUARD" 2>/dev/null)"
result_37_rc=$?
if [[ "$result_37_rc" -eq 0 ]] && ! echo "$result_37_out" | grep -q '"deny"'; then
    ok 37 "no command field = allow"
else
    bad 37 "no command field = allow" "rc=$result_37_rc out=$result_37_out"
fi

# ═══════════════════════════════════════════════════════════════════════════════
# Summary
# ═══════════════════════════════════════════════════════════════════════════════
echo ""
echo "──────────────────────────────"
echo "sops-decrypt-guard: $pass passed, $fail failed (of 37)"
echo "──────────────────────────────"
[[ "$fail" -eq 0 ]]
