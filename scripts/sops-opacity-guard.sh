#!/usr/bin/env bash
# sops-opacity-guard.sh — Command guard for SOPS/age thread opacity.
# Used by Claude hooks to block decryption and key exposure in agent context.
#
# Input: command string as $1
# Exit: 0 = ALLOW, 2 = BLOCK
#
# BLOCKED operations:
#   - sops -d / --decrypt (decryption)
#   - sops exec-env (environment injection)
#   - Reading age key files (*keys.txt, *age-key*)
#   - ansible-vault view/decrypt
#   - Piping sops decrypt to remote (| ssh)
#   - SOPS_AGE_KEY=xxx inline exposure
#
# ALLOWED operations:
#   - sops --set (writes ciphertext)
#   - sops filestatus (metadata only)
#   - sops -e / --encrypt
set -euo pipefail

CMD="${1:-}"

if [[ -z "$CMD" ]]; then
  echo "Usage: sops-opacity-guard.sh <command-string>" >&2
  exit 1
fi

block() {
  echo "BLOCKED: $1" >&2
  exit 2
}

# ── SOPS_AGE_KEY inline (test 14) — check first, highest priority ───────────
if [[ "$CMD" =~ SOPS_AGE_KEY= ]]; then
  block "inline SOPS_AGE_KEY exposure"
fi

# ── sops decrypt operations (tests 5, 6, 13) ────────────────────────────────
if [[ "$CMD" =~ sops[[:space:]]+(.*[[:space:]])?-d[[:space:]] ]] || \
   [[ "$CMD" =~ sops[[:space:]]+-d[[:space:]] ]] || \
   [[ "$CMD" =~ sops[[:space:]].*--decrypt ]]; then
  block "sops decrypt"
fi

# ── sops exec-env / exec-file (test 7) ──────────────────────────────────────
if [[ "$CMD" =~ sops[[:space:]].*exec-(env|file) ]]; then
  block "sops exec-env/exec-file"
fi

# ── age key file reads (tests 10, 11) ───────────────────────────────────────
if [[ "$CMD" =~ keys\.txt ]] && [[ "$CMD" =~ (sops|age|\.config) ]]; then
  block "age key file read"
fi

if [[ "$CMD" =~ age-key ]]; then
  block "age key file read"
fi

# ── ansible-vault view/decrypt (test 12) ────────────────────────────────────
if [[ "$CMD" =~ ansible-vault[[:space:]]+(view|decrypt) ]]; then
  block "ansible-vault decrypt/view"
fi

# ── Safe operations: allow explicitly ────────────────────────────────────────
# sops --set, sops filestatus, sops -e/--encrypt are all safe (write ciphertext)

exit 0
