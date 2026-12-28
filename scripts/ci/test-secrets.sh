#!/usr/bin/env bash
# CI job: run secrets tests with throwaway keys.
# Requires: sops, age, python3 (with PyYAML).
# Never touches real keys or secrets.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

echo "=== Installing test dependencies ==="
# age and sops may not be on CI runners
if ! command -v age-keygen &>/dev/null; then
  sudo apt-get update -qq && sudo apt-get install -y -qq age >/dev/null
fi
if ! command -v sops &>/dev/null; then
  SOPS_VER="3.9.4"
  curl -sLo /tmp/sops.deb "https://github.com/getsops/sops/releases/download/v${SOPS_VER}/sops_${SOPS_VER}_amd64.deb"
  sudo dpkg -i /tmp/sops.deb
fi
python3 -c "import yaml" 2>/dev/null || pip install --quiet pyyaml

echo ""
echo "=== SOPS wrapper tests (31) ==="
bash "$REPO/scripts/tests/test-sops-homelab.sh"

echo ""
echo "=== Secret generate tests (13) ==="
bash "$REPO/tests/test-secret-generate.sh"

echo ""
echo "=== no_log audit (2) ==="
bash "$REPO/tests/test-nolog-audit.sh"

echo ""
echo "=== All secrets tests passed ==="
