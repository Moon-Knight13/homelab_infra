#!/usr/bin/env bash
# Tests for the store-credentials Ansible role — runs against localhost with
# a mock bw-homelab.sh. No real vault, no SSH. Requires ansible-playbook.
#
# Usage: bash scripts/tests/test-store-credentials-role.sh
# Exit: 0 all pass, 1 otherwise.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0

ok()  { echo "PASS $1"; pass=$((pass + 1)); }
bad() { echo "FAIL $1: $2"; fail=$((fail + 1)); }

# Check ansible-playbook available
if ! command -v ansible-playbook &>/dev/null; then
  echo "SKIP: ansible-playbook not found"
  exit 0
fi

# ── Setup: mock bw-homelab.sh ────────────────────────────────────────────────
SHIMS="$TMP/shims"
mkdir -p "$SHIMS"

# Mock that logs calls and returns opaque output
cat > "$SHIMS/bw-homelab.sh" <<'MOCK'
#!/usr/bin/env bash
LOG="${BW_HOMELAB_MOCK_LOG:-/tmp/bw-homelab-mock.log}"
echo "$@" >> "$LOG"
case "$1" in
  upsert)
    name="${2:-unknown}"
    echo "stored: Homelab/$name"
    ;;
  pipe)
    name="${2:-unknown}"
    shift 2
    echo "piped to: $*"
    ;;
  get-handle)
    name="${2:-unknown}"
    echo "Homelab/$name: exists"
    ;;
  *)
    echo "mock: $*"
    ;;
esac
MOCK
chmod +x "$SHIMS/bw-homelab.sh"

MOCK_LOG="$TMP/mock-calls.log"
export BW_HOMELAB_MOCK_LOG="$MOCK_LOG"

export ANSIBLE_ROLES_PATH="$REPO/ansible/roles"

# ── Inventory ────────────────────────────────────────────────────────────────
cat > "$TMP/inventory" <<INV
[local]
localhost ansible_connection=local ansible_python_interpreter=$(command -v python3)
INV

# ── Test 1: Role fails gracefully when bw-homelab.sh missing ────────────────
cat > "$TMP/test-missing.yml" <<PLAY
---
- hosts: localhost
  gather_facts: false
  roles:
    - role: store-credentials
      vars:
        credential_name: "test-cred"
        bw_homelab_path: "/nonexistent/bw-homelab.sh"
PLAY

output="$(ansible-playbook -i "$TMP/inventory" "$TMP/test-missing.yml" 2>&1 || true)"

if echo "$output" | grep -qiE '(failed|fatal|FAILED)'; then
  if echo "$output" | grep -qiE '(bw-homelab|not found|missing|does not exist)'; then
    ok "missing-wrapper-fails"
  else
    bad "missing-wrapper-fails" "failed but without clear message about wrapper"
  fi
else
  bad "missing-wrapper-fails" "did not fail when wrapper missing"
fi

# ── Test 2: Role registers opaque handle, not secret value ──────────────────
cat > "$TMP/test-handle.yml" <<PLAY
---
- hosts: localhost
  gather_facts: false
  roles:
    - role: store-credentials
      vars:
        credential_name: "handle-test"
        bw_homelab_path: "$SHIMS/bw-homelab.sh"

  tasks:
    - name: Show registered result
      debug:
        var: credential_result
PLAY

output="$(ansible-playbook -i "$TMP/inventory" "$TMP/test-handle.yml" 2>&1 || true)"

if echo "$output" | grep -q 'stored: Homelab/handle-test'; then
  if echo "$output" | grep -qiE '(password|secret|value.*:.*[a-zA-Z0-9]{8,})'; then
    bad "opaque-handle" "secret value leaked in output"
  else
    ok "opaque-handle"
  fi
else
  bad "opaque-handle" "expected 'stored: Homelab/handle-test' in output; got: $(echo "$output" | tail -5)"
fi

# ── Test 3: credential_generate calls upsert with --generate ────────────────
true > "$MOCK_LOG"  # clear previous calls

cat > "$TMP/test-generate.yml" <<PLAY
---
- hosts: localhost
  gather_facts: false
  roles:
    - role: store-credentials
      vars:
        credential_name: "gen-test"
        credential_generate: true
        credential_length: 48
        bw_homelab_path: "$SHIMS/bw-homelab.sh"
PLAY

output="$(ansible-playbook -i "$TMP/inventory" "$TMP/test-generate.yml" 2>&1 || true)"

if [[ -f "$MOCK_LOG" ]] && grep -q 'upsert' "$MOCK_LOG"; then
  call_line="$(grep 'upsert' "$MOCK_LOG" | tail -1)"
  if echo "$call_line" | grep -q -- '--generate'; then
    if echo "$call_line" | grep -q -- '--length 48'; then
      ok "generate-flag"
    else
      bad "generate-flag" "--length 48 not passed; got: $call_line"
    fi
  else
    bad "generate-flag" "--generate not passed; got: $call_line"
  fi
else
  bad "generate-flag" "upsert never called; log: $(cat "$MOCK_LOG" 2>/dev/null || echo 'empty')"
fi

# ── Summary ──────────────────────────────────────────────────────────────────
echo ""
echo "──────────────────────────────"
echo "store-credentials role tests: $pass passed, $fail failed"
echo "──────────────────────────────"
[[ "$fail" -eq 0 ]]
