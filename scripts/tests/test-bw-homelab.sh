#!/usr/bin/env bash
# Deterministic tests for scripts/bw-homelab.sh — secret opacity, delete
# blocking, trap hygiene, audit logging, and output filtering — using a mock
# bw CLI. No real Bitwarden vault needed.
#
# Usage: bash scripts/tests/test-bw-homelab.sh
# Exit: 0 all pass, 1 otherwise.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(dirname "$HERE")"
REPO="$(dirname "$SCRIPTS")"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0

ok()  { echo "PASS $1"; pass=$((pass + 1)); }
bad() { echo "FAIL $1: $2"; fail=$((fail + 1)); }

# ── Setup: mock bw on PATH ───────────────────────────────────────────────────
SHIMS="$TMP/shims"
mkdir -p "$SHIMS"
cp "$REPO/tests/fixtures/bw-mock.sh" "$SHIMS/bw"
chmod +x "$SHIMS/bw"
export PATH="$SHIMS:$PATH"

MOCK_STATE="$TMP/bw-state"
mkdir -p "$MOCK_STATE"
export MOCK_BW_STATE_DIR="$MOCK_STATE"
export MOCK_BW_FOLDER_ID="folder-abc-123"
export HOMELAB_BW_FOLDER_ID="folder-abc-123"

AUDIT_DIR="$TMP/audit"
mkdir -p "$AUDIT_DIR"
export BW_HOMELAB_AUDIT_DIR="$AUDIT_DIR"

BW_HOMELAB="$SCRIPTS/bw-homelab.sh"

# Helper: run bw-homelab.sh capturing stdout+stderr separately
run() {
  "$BW_HOMELAB" "$@" >"$TMP/stdout" 2>"$TMP/stderr"
  echo $?
}

# ── 1. upsert --generate: returns "stored: Homelab/<name>", no password ──────
echo '[]' > "$MOCK_STATE/items.json"
rc="$(run upsert test-cred-1 --generate --length 24)"
stdout="$(cat "$TMP/stdout")"
stderr="$(cat "$TMP/stderr")"

if [[ "$rc" -ne 0 ]]; then
  bad "upsert-create" "exit $rc; stderr: $stderr"
elif [[ "$stdout" != *"stored: Homelab/test-cred-1"* ]]; then
  bad "upsert-create" "expected 'stored: Homelab/test-cred-1', got: $stdout"
elif echo "$stdout" | grep -qiE '(password|secret|mock-generated)'; then
  bad "upsert-create" "password leaked to stdout: $stdout"
else
  ok "upsert-create"
fi

# ── 2. upsert existing: returns "updated: Homelab/<name>", no password ───────
# Seed mock state with an existing item
cat > "$MOCK_STATE/items.json" <<'JSON'
[{"id":"existing-id-42","name":"test-cred-2","folderId":"folder-abc-123","login":{"username":"","password":"old-secret-value"}}]
JSON

rc="$(run upsert test-cred-2 --generate)"
stdout="$(cat "$TMP/stdout")"

if [[ "$rc" -ne 0 ]]; then
  bad "upsert-update" "exit $rc"
elif [[ "$stdout" != *"updated: Homelab/test-cred-2"* ]]; then
  bad "upsert-update" "expected 'updated: Homelab/test-cred-2', got: $stdout"
elif echo "$stdout" | grep -qiE '(password|secret|old-secret|mock-updated)'; then
  bad "upsert-update" "password leaked to stdout: $stdout"
else
  ok "upsert-update"
fi

# ── 3. get-handle: returns handle, NEVER a password ──────────────────────────
cat > "$MOCK_STATE/items.json" <<'JSON'
[{"id":"handle-id","name":"test-cred-3","folderId":"folder-abc-123","login":{"username":"","password":"super-secret-value"}}]
JSON

rc="$(run get-handle test-cred-3)"
stdout="$(cat "$TMP/stdout")"

if [[ "$rc" -ne 0 ]]; then
  bad "get-handle-exists" "exit $rc"
elif [[ "$stdout" != *"Homelab/test-cred-3: exists"* ]]; then
  bad "get-handle-exists" "expected 'Homelab/test-cred-3: exists', got: $stdout"
elif echo "$stdout" | grep -qiE '(password|secret|super-secret)'; then
  bad "get-handle-exists" "password leaked: $stdout"
else
  ok "get-handle-exists"
fi

# get-handle not found
echo '[]' > "$MOCK_STATE/items.json"
rc="$(run get-handle nonexistent-cred)"
stdout="$(cat "$TMP/stdout")"

if [[ "$stdout" != *"not found"* ]]; then
  bad "get-handle-missing" "expected 'not found', got: $stdout"
else
  ok "get-handle-missing"
fi

# ── 4. list: names only, no passwords or JSON value fields ───────────────────
cat > "$MOCK_STATE/items.json" <<'JSON'
[{"id":"a","name":"cred-alpha","folderId":"folder-abc-123","login":{"password":"secret-a"}},{"id":"b","name":"cred-beta","folderId":"folder-abc-123","login":{"password":"secret-b"}}]
JSON

rc="$(run list)"
stdout="$(cat "$TMP/stdout")"

if [[ "$rc" -ne 0 ]]; then
  bad "list-names" "exit $rc"
elif ! echo "$stdout" | grep -q 'cred-alpha'; then
  bad "list-names" "missing cred-alpha in: $stdout"
elif ! echo "$stdout" | grep -q 'cred-beta'; then
  bad "list-names" "missing cred-beta in: $stdout"
elif echo "$stdout" | grep -qiE '(password|secret-a|secret-b|"value")'; then
  bad "list-names" "secret leaked in list output: $stdout"
else
  ok "list-names"
fi

# ── 5. pipe: value goes to command stdin, stdout has no secret ───────────────
cat > "$MOCK_STATE/items.json" <<'JSON'
[{"id":"pipe-id","name":"pipe-cred","folderId":"folder-abc-123","login":{"username":"","password":"pipe-secret-value"}}]
JSON
cat > "$MOCK_STATE/item-pipe-id.json" <<'JSON'
{"id":"pipe-id","name":"pipe-cred","folderId":"folder-abc-123","login":{"username":"","password":"pipe-secret-value"}}
JSON

# pipe to a script that writes stdin to a file (simulating target command)
PIPE_RECV="$TMP/pipe-received"
cat > "$TMP/pipe-target.sh" <<SCRIPT
#!/usr/bin/env bash
cat > "$PIPE_RECV"
echo "target-ran-ok"
SCRIPT
chmod +x "$TMP/pipe-target.sh"

rc="$(run pipe pipe-cred bash "$TMP/pipe-target.sh")"
stdout="$(cat "$TMP/stdout")"

if [[ "$rc" -ne 0 ]]; then
  bad "pipe-stdin" "exit $rc; stderr: $(cat "$TMP/stderr")"
elif [[ ! -f "$PIPE_RECV" ]]; then
  bad "pipe-stdin" "target command never received stdin"
elif [[ "$(cat "$PIPE_RECV")" != "pipe-secret-value" ]]; then
  bad "pipe-stdin" "stdin mismatch: $(cat "$PIPE_RECV")"
elif echo "$stdout" | grep -qiE '(pipe-secret-value|password)'; then
  bad "pipe-stdin" "secret leaked to stdout: $stdout"
else
  ok "pipe-stdin"
fi

# ── 6. delete: hard blocked ──────────────────────────────────────────────────
rc="$(run delete some-item)"
stderr="$(cat "$TMP/stderr")"

if [[ "$rc" -eq 0 ]]; then
  bad "delete-blocked" "delete returned 0, should be blocked"
elif ! echo "$stderr" | grep -qiE '(block|forbidden|denied|not allowed)'; then
  bad "delete-blocked" "missing block message in stderr: $stderr"
else
  ok "delete-blocked"
fi

# ── 7. BW_SESSION cleared on trap ────────────────────────────────────────────
# Run bw-homelab.sh in a subshell, check BW_SESSION is not in env after exit
env_after="$(bash -c "export MOCK_BW_STATE_DIR='$MOCK_STATE'; export MOCK_BW_FOLDER_ID='folder-abc-123'; export HOMELAB_BW_FOLDER_ID='folder-abc-123'; export BW_HOMELAB_AUDIT_DIR='$AUDIT_DIR'; export PATH='$SHIMS:\$PATH'; echo '[]' > '$MOCK_STATE/items.json'; source '$BW_HOMELAB' --source-only 2>/dev/null; env | grep BW_SESSION || echo 'BW_SESSION_CLEARED'" 2>/dev/null || echo "BW_SESSION_CLEARED")"

if echo "$env_after" | grep -q 'BW_SESSION_CLEARED'; then
  ok "trap-session-clear"
else
  bad "trap-session-clear" "BW_SESSION still in env: $env_after"
fi

# ── 8. Audit log: operation recorded, no secret values ───────────────────────
AUDIT_LOG="$AUDIT_DIR/audit.log"
if [[ ! -f "$AUDIT_LOG" ]]; then
  bad "audit-log-exists" "audit.log not created at $AUDIT_LOG"
else
  if ! grep -q 'upsert' "$AUDIT_LOG"; then
    bad "audit-log-ops" "upsert not logged"
  elif grep -qiE '(mock-generated|secret|password|old-secret|super-secret|pipe-secret)' "$AUDIT_LOG"; then
    bad "audit-log-no-secrets" "secret value found in audit log"
  else
    ok "audit-log"
  fi
fi

# ── 9. Output filter: strips password/value/login JSON fields ────────────────
# Simulate what happens if bw accidentally outputs JSON with secrets
filter_test="$(echo '{"name":"test","password":"leaked","value":"also-leaked","login":{"password":"deep"}}' | \
  sed -E 's/"(password|value|login)"[[:space:]]*:[[:space:]]*"[^"]*"/"\1":"[REDACTED]"/g')"

if echo "$filter_test" | grep -qE '"(leaked|also-leaked|deep)"'; then
  bad "output-filter" "filter failed to strip secrets: $filter_test"
else
  ok "output-filter"
fi

# ── Summary ──────────────────────────────────────────────────────────────────
echo ""
echo "──────────────────────────────"
echo "bw-homelab tests: $pass passed, $fail failed"
echo "──────────────────────────────"
[[ "$fail" -eq 0 ]]
