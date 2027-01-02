#!/usr/bin/env bash
# sops-decrypt-guard.sh — PreToolUse Bash guard.
# Deployed to ~/.claude/hooks/ by deploy-hq.sh for fleet-wide coverage.
#
# Blocks sops decrypt, ansible-vault view/decrypt, SOPS_AGE_KEY= inline.
# See .claude/hooks/sops-decrypt-guard.sh for full documentation.
#
# Exit protocol: 0 + deny JSON = blocked, 0 + no output = allow, 2 = fail-closed.
set -euo pipefail
trap 'echo "sops-decrypt-guard: internal error — blocking (fail closed)" >&2; exit 2' ERR

# Double-fire prevention: if project registers this hook, skip user-level copy.
HOOK_NAME="sops-decrypt-guard.sh"
if [[ -n "${CLAUDE_PROJECT_DIR:-}" ]]; then
    _proj_settings="$CLAUDE_PROJECT_DIR/.claude/settings.json"
    if [[ -f "$_proj_settings" ]] && grep -q "$HOOK_NAME" "$_proj_settings" 2>/dev/null; then
        exit 0
    fi
fi

_SOPS_INPUT="$(cat)"
[[ -z "$_SOPS_INPUT" ]] && exit 2

export _SOPS_GUARD_INPUT="$_SOPS_INPUT"

verdict="$(python3 -I <<'PYEOF'
import os, json, shlex, re, sys

raw = os.environ.get("_SOPS_GUARD_INPUT", "")
try:
    data = json.loads(raw)
    if not isinstance(data, dict):
        print("error"); sys.exit(0)
    cmd = data.get("tool_input", {}).get("command", "")
except Exception:
    print("error"); sys.exit(0)

if not cmd:
    print("allow"); sys.exit(0)

# Strip heredoc bodies
cmd = re.sub(
    r"<<-?\s*['\"]?(\w+)['\"]?.*?^\1",
    "", cmd, flags=re.MULTILINE | re.DOTALL,
)
if not cmd.strip():
    print("allow"); sys.exit(0)

# Join backslash line continuations
cmd = cmd.replace("\\\n", " ")

TEXT_CMDS = frozenset({
    "grep", "egrep", "fgrep", "rg", "ag",
    "echo", "printf", "cat", "head", "tail", "less", "more",
    "git", "sed", "awk", "perl",
    "python", "python3", "ruby", "node",
    "read", "test", "[", "[[", "true", "false",
    "diff", "wc", "sort", "uniq", "tr", "cut", "tee",
})

SOPS_SAFE = frozenset({
    "--set", "set", "-e", "--encrypt", "encrypt", "--version",
    "filestatus", "updatekeys", "groups", "publish", "keys",
    "--input-type", "--output-type",
})

def get_words(segment):
    segment = segment.strip()
    if not segment:
        return []
    try:
        return shlex.split(segment)
    except ValueError:
        return segment.split()

def strip_wrappers(words):
    i = 0
    while i < len(words):
        w = words[i].split("/")[-1]
        if w in ("sudo", "env", "command", "nice", "nohup", "timeout", "strace"):
            i += 1
            while i < len(words) and words[i].startswith("-"):
                i += 1
            if w == "env":
                while i < len(words) and "=" in words[i] and not words[i].startswith("-"):
                    i += 1
        else:
            break
    return words[i:]

def check_segment(words):
    words = strip_wrappers(words)
    if not words:
        return None
    binary = words[0].split("/")[-1]

    if binary in TEXT_CMDS:
        return None

    # Recurse into shell -c and eval
    if binary in ("bash", "sh", "zsh", "dash") and len(words) > 2 and words[1] == "-c":
        inner = " ".join(words[2:])
        return check_command(inner)
    if binary == "eval" and len(words) > 1:
        inner = " ".join(words[1:])
        return check_command(inner)

    # SOPS_AGE_KEY= anywhere in the segment
    for w in words:
        if "SOPS_AGE_KEY=" in w:
            return "age_key"

    if binary == "sops":
        args = words[1:]
        if not args:
            return None
        for a in args:
            if a in SOPS_SAFE:
                return None
        for a in args:
            if a == "--decrypt":
                return "sops"
            if a in ("decrypt", "exec-env", "exec-file", "edit"):
                return "sops"
            if a.startswith("-") and not a.startswith("--") and "d" in a:
                return "sops"
        non_flags = [a for a in args if not a.startswith("-")]
        if non_flags:
            return "sops"
        return None

    if binary == "ansible-vault":
        args = words[1:]
        for a in args:
            if a in ("view", "decrypt"):
                return "vault"
        return None

    return None

def check_command(cmd_str):
    for seg in re.split(r"\s*(?:;|\|\||&&|\|)\s*", cmd_str):
        words = get_words(seg)
        if not words:
            continue
        result = check_segment(words)
        if result:
            return result
    return None

result = check_command(cmd)
print(result if result else "allow")
PYEOF
)" || { echo "sops-decrypt-guard: python parse failed — blocking (fail closed)" >&2; exit 2; }

unset _SOPS_GUARD_INPUT

SOPS_MSG="SOPS decrypt operations are operator-only. Secrets are opaque to threads. For automated decryption in Ansible, use community.sops.load_vars in playbook pre_tasks — see ansible/playbooks/coolify.yml for the pattern. Never create manual sops -d wrapper scripts."
VAULT_MSG="ansible-vault view/decrypt is operator-only. Secrets are opaque to threads. Use ansible-vault encrypt_string to produce ciphertext. For secrets in playbooks, use community.sops.load_vars in pre_tasks — see ansible/playbooks/coolify.yml for the pattern."
AGE_MSG="SOPS decrypt operations are operator-only. Secrets are opaque to threads. Inline SOPS_AGE_KEY= exposes the private key. For automated decryption in Ansible, use community.sops.load_vars in playbook pre_tasks — see ansible/playbooks/coolify.yml for the pattern. Never create manual sops -d wrapper scripts."

deny() {
    python3 -I -c '
import json, sys
out = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": sys.argv[1]}}
print(json.dumps(out))
' "$1"
    exit 0
}

case "$verdict" in
    allow)   exit 0 ;;
    sops)    deny "$SOPS_MSG" ;;
    vault)   deny "$VAULT_MSG" ;;
    age_key) deny "$AGE_MSG" ;;
    error)
        echo "sops-decrypt-guard: input parse error — blocking (fail closed)" >&2
        exit 2
        ;;
    *)
        echo "sops-decrypt-guard: unexpected verdict '$verdict' — blocking (fail closed)" >&2
        exit 2
        ;;
esac
