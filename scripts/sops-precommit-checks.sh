#!/usr/bin/env bash
# sops-precommit-checks.sh — Pre-commit hook checks for SOPS+age.
# Blocks: age secret key commits, unencrypted .sops.yml files.
# Allows: properly encrypted .sops.yml, .sops.yaml config.
#
# Input: list of staged file paths as arguments
# Exit: 0 = all clear, 1 = blocked
set -euo pipefail

BLOCKED=false

for file in "$@"; do
  [[ -f "$file" ]] || continue

  # ── Check 1: AGE-SECRET-KEY- pattern in file content ─────────────────────
  if grep -q 'AGE-SECRET-KEY-' "$file" 2>/dev/null; then
    echo "BLOCKED: $file contains AGE-SECRET-KEY- pattern" >&2
    BLOCKED=true
    continue
  fi

  # ── Check 2: keys.txt in sops/age path ──────────────────────────────────
  if [[ "$file" =~ sops/age/keys\.txt ]] || [[ "$file" =~ \.config/sops/age/keys\.txt ]]; then
    echo "BLOCKED: $file is an age key file" >&2
    BLOCKED=true
    continue
  fi

  # ── Check 3: .sops.yml files must be properly encrypted ─────────────────
  if [[ "$file" =~ \.sops\.yml$ ]]; then
    # Must have sops: metadata block
    if ! grep -q '^sops:' "$file" 2>/dev/null; then
      echo "BLOCKED: $file is a .sops.yml file but is NOT encrypted (missing sops: metadata)" >&2
      BLOCKED=true
      continue
    fi

    # Check for plaintext values (non-ENC) in key: value lines before sops: block
    has_encrypted_regex=false
    grep -q 'encrypted_regex' "$file" 2>/dev/null && has_encrypted_regex=true

    in_sops_block=false
    while IFS= read -r line; do
      [[ "$line" =~ ^sops: ]] && in_sops_block=true
      $in_sops_block && continue
      [[ "$line" =~ ^[[:space:]]*# ]] && continue
      [[ -z "$line" ]] && continue

      if [[ "$line" =~ ^[a-zA-Z_][a-zA-Z0-9_]*:[[:space:]] ]]; then
        val="${line#*: }"
        if ! [[ "$val" =~ ^ENC\[AES256_GCM, ]]; then
          if [[ "$has_encrypted_regex" == "true" ]]; then
            continue
          fi
          echo "BLOCKED: $file contains unencrypted value" >&2
          BLOCKED=true
          break
        fi
      fi
    done < "$file"
  fi

  # ── .sops.yaml config files are always allowed (public key only) ────────
  # No check needed — they pass through
done

if [[ "$BLOCKED" == "true" ]]; then
  exit 1
fi

exit 0
