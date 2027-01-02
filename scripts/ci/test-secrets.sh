#!/usr/bin/env bash
# CI job: run secrets tests with throwaway keys.
# Prereqs (installed by CI workflow): sops, age, python3-yaml.
# Never touches real keys or secrets.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

echo "=== SOPS decrypt guard hook tests (37) ==="
bash "$REPO/scripts/tests/test-sops-decrypt-guard.sh"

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
