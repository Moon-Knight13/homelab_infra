#!/usr/bin/env bash
# sops-setup.sh — One-time age keypair setup for SOPS secrets management.
# Private key goes directly to file, never to stdout/stderr/logs.
# Only public key is displayed and written to .sops.yaml.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KEY_DIR="$HOME/.config/sops/age"
KEY_FILE="$KEY_DIR/keys.txt"
SOPS_CONFIG="$REPO/.sops.yaml"
PLACEHOLDER="age1PLACEHOLDER_REPLACE_WITH_YOUR_PUBLIC_KEY"

# ── Dependency checks ────────────────────────────────────────────────────────
missing=()
command -v age-keygen &>/dev/null || missing+=("age")
command -v sops &>/dev/null || missing+=("sops")

if [[ ${#missing[@]} -gt 0 ]]; then
  echo "ERROR: missing required tools: ${missing[*]}" >&2
  echo "" >&2
  echo "Install instructions:" >&2
  echo "  age:  https://github.com/FiloSottile/age#installation" >&2
  echo "        Debian/Ubuntu: sudo apt install age" >&2
  echo "        macOS: brew install age" >&2
  echo "  sops: https://github.com/getsops/sops#install" >&2
  echo "        Debian/Ubuntu: download .deb from GitHub releases (>= 3.11.0)" >&2
  echo "        macOS: brew install sops" >&2
  exit 1
fi

# ── Verify sops version >= 3.11.0 (exec-env log bug fix) ────────────────────
sops_version="$(sops --version 2>/dev/null | grep -oP '\d+\.\d+\.\d+' | head -1 || echo "0.0.0")"
IFS='.' read -r major minor _patch <<< "$sops_version"
if [[ "$major" -lt 3 ]] || { [[ "$major" -eq 3 ]] && [[ "$minor" -lt 11 ]]; }; then
  echo "WARNING: sops $sops_version detected. Version >= 3.11.0 required (CVE AIKIDO-2025-10668 fix)." >&2
fi

# ── Key generation or extraction ─────────────────────────────────────────────
public_key=""

if [[ -f "$KEY_FILE" ]]; then
  echo "age key already exists at $KEY_FILE — skipping keygen."
  public_key="$(grep -oP 'public key: \Kage1\S+' "$KEY_FILE" 2>/dev/null || true)"
  if [[ -z "$public_key" ]]; then
    public_key="$(age-keygen -y "$KEY_FILE" 2>/dev/null)"
  fi
else
  mkdir -p "$KEY_DIR"
  keygen_output="$(age-keygen -o "$KEY_FILE" 2>&1)"
  public_key="$(echo "$keygen_output" | grep -oP 'age1\S+')"
  echo "age keypair generated."
fi

if [[ -z "$public_key" ]]; then
  echo "ERROR: failed to extract public key" >&2
  exit 1
fi

# ── Lock down key file permissions ───────────────────────────────────────────
chmod 600 "$KEY_FILE"

# ── Update .sops.yaml with real public key ───────────────────────────────────
if [[ -f "$SOPS_CONFIG" ]]; then
  if grep -qF "$PLACEHOLDER" "$SOPS_CONFIG"; then
    sed -i "s/$PLACEHOLDER/$public_key/g" "$SOPS_CONFIG"
    echo ".sops.yaml updated with public key."

    cd "$REPO"
    git add .sops.yaml
    git commit -m "$(cat <<EOF
chore: set age public key in .sops.yaml

Replace placeholder with generated age public key for SOPS encryption.
Public key only — no private material in this commit.

Co-Authored-By: Claude Opus 4.6 (1M context) <noreply@anthropic.com>
EOF
)"
    echo ".sops.yaml committed."
  else
    echo ".sops.yaml already has a real key (no placeholder found)."
  fi
else
  echo "WARNING: .sops.yaml not found at $SOPS_CONFIG" >&2
fi

# ── Operator prompt ──────────────────────────────────────────────────────────
echo ""
echo "┌──────────────────────────────────────────────────────────────┐"
echo "│  SOPS+age setup complete                                    │"
echo "│                                                             │"
echo "│  Public key: $public_key"
echo "│  Key file:   $KEY_FILE"
echo "│                                                             │"
echo "│  ACTION REQUIRED: Back up your age private key.             │"
echo "│  Store the contents of $KEY_FILE"
echo "│  as a Bitwarden Secure Note named 'homelab-age-key'.        │"
echo "│  This is a one-time manual step.                            │"
echo "│                                                             │"
echo "│  DO NOT share, commit, or paste the private key anywhere.   │"
echo "└──────────────────────────────────────────────────────────────┘"
