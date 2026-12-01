#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=scripts/lib/subsystems.sh disable=SC1090,SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/subsystems.sh"

if ! subsystem_enabled bmad; then
  subsystem_skip_notice bmad "BMAD install"
  exit 0
fi

if [[ "${BMAD_ENABLED:-1}" != "1" ]]; then
  echo "BMAD install disabled (BMAD_ENABLED=${BMAD_ENABLED})."
  exit 0
fi

BMAD_VERSION="${BMAD_VERSION:-6.9.0}"
BMAD_INSTALL_SHA256="${BMAD_INSTALL_SHA256:-}"
MARKER_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
MARKER_FILE="$MARKER_DIR/.template-bmad-version"
mkdir -p "$MARKER_DIR"

# The installer writes its output relative to the cwd, so pin to the repo root
# no matter where this script is invoked from.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

# BMAD_FORCE=1 bypasses the version marker (operator knob for cleanup reinstalls).
if [[ "${BMAD_FORCE:-0}" != "1" ]] \
  && [[ -f "$MARKER_FILE" ]] && grep -q "^${BMAD_VERSION}$" "$MARKER_FILE"; then
  echo "BMAD already installed at ${BMAD_VERSION}."
  exit 0
fi

PACK_DIR="$(mktemp -d)"
TARBALL_NAME="$(npm pack "bmad-method@${BMAD_VERSION}" --pack-destination "$PACK_DIR" 2>/dev/null)"
TARBALL="$PACK_DIR/$TARBALL_NAME"

if [[ ! -f "$TARBALL" ]]; then
  echo "ERROR: Failed to download bmad-method@${BMAD_VERSION} tarball." >&2
  rm -rf "$PACK_DIR"
  exit 1
fi

if [[ -z "$BMAD_INSTALL_SHA256" ]]; then
  echo "ERROR: BMAD_INSTALL_SHA256 is required for secure package verification."
  echo "Set it in your environment or .env (do not hardcode secrets in repo files)."
  rm -rf "$PACK_DIR"
  exit 1
fi

ACTUAL_SHA256="$(sha256sum "$TARBALL" | awk '{print $1}')"
if [[ "$ACTUAL_SHA256" != "$BMAD_INSTALL_SHA256" ]]; then
  echo "ERROR: bmad-method package checksum mismatch."
  echo "Expected: $BMAD_INSTALL_SHA256"
  echo "Actual:   $ACTUAL_SHA256"
  rm -rf "$PACK_DIR"
  exit 1
fi

npx -y "$TARBALL" install --directory "$REPO_ROOT" \
  --modules bmm --tools claude-code --yes
rm -rf "$PACK_DIR"

# Only record success if the installer actually produced output at the repo
# root; otherwise leave the marker absent so the next start retries.
if [[ ! -d "$REPO_ROOT/_bmad" ]]; then
  echo "ERROR: BMAD installer finished but $REPO_ROOT/_bmad is missing — not writing version marker." >&2
  exit 1
fi

echo "$BMAD_VERSION" > "$MARKER_FILE"
echo "BMAD install complete."
