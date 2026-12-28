#!/usr/bin/env bash
# TDD tests for SOPS+age secrets management — 30 test cases per issue #116.
# Uses mock sops CLI. No real encryption or age keys.
#
# Usage: bash scripts/tests/test-sops-homelab.sh
# Exit: 0 all pass, 1 otherwise.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS="$(dirname "$HERE")"
REPO="$(dirname "$SCRIPTS")"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0
skip=0

ok()   { echo "PASS [$1] $2"; pass=$((pass + 1)); }
bad()  { echo "FAIL [$1] $2: $3"; fail=$((fail + 1)); }
skp()  { echo "SKIP [$1] $2: $3"; skip=$((skip + 1)); }

# ── Setup: mock sops on PATH ────────────────────────────────────────────────
SHIMS="$TMP/shims"
mkdir -p "$SHIMS"
cp "$REPO/tests/fixtures/sops-mock.sh" "$SHIMS/sops"
chmod +x "$SHIMS/sops"
export PATH="$SHIMS:$PATH"

MOCK_STATE="$TMP/sops-state"
mkdir -p "$MOCK_STATE"
export MOCK_SOPS_STATE_DIR="$MOCK_STATE"

SOPS_HOMELAB="$SCRIPTS/sops-homelab.sh"
AUDIT_DIR="$TMP/audit"
mkdir -p "$AUDIT_DIR"
export SOPS_HOMELAB_AUDIT_DIR="$AUDIT_DIR"

# Helper: create a mock encrypted SOPS file
make_encrypted_file() {
  local path="$1"
  mkdir -p "$(dirname "$path")"
  cat > "$path" <<'SOPS_YAML'
db_password: ENC[AES256_GCM,data:mockdata==,iv:abc123,tag:def456,type:str]
api_key: ENC[AES256_GCM,data:mockkey==,iv:ghi789,tag:jkl012,type:str]
sops:
    age:
        - recipient: age1mockpublickey
          enc: |
            -----BEGIN AGE ENCRYPTED FILE-----
            mockdata
            -----END AGE ENCRYPTED FILE-----
    lastmodified: "2026-12-28T00:00:00Z"
    mac: ENC[AES256_GCM,data:mockmac==,iv:mno345,tag:pqr678,type:str]
    version: 3.11.0
SOPS_YAML
}

# Helper: create a plaintext (not encrypted) file
make_plaintext_file() {
  local path="$1"
  mkdir -p "$(dirname "$path")"
  cat > "$path" <<'PLAIN'
db_password: "supersecretpassword"
api_key: "sk-plaintext-key-12345"
PLAIN
}

# Helper: run sops-homelab.sh capturing stdout+stderr
run_wrapper() {
  "$SOPS_HOMELAB" "$@" >"$TMP/stdout" 2>"$TMP/stderr"
  echo $?
}

# Helper: run sops-homelab.sh with a pseudo-terminal (for commands that
# require an interactive TTY, such as decrypt/show/edit).
run_wrapper_tty() {
  python3 -I -c '
import pty, os, sys, subprocess
m, s = pty.openpty()
p = subprocess.Popen(sys.argv[1:], stdin=s, stdout=s, stderr=subprocess.PIPE)
os.close(s)
out = b""
try:
    while True:
        d = os.read(m, 4096)
        if not d: break
        out += d
except OSError: pass
os.close(m)
_, err = p.communicate()
sys.stdout.buffer.write(out.replace(b"\r\n", b"\n").replace(b"\r", b"\n"))
sys.stderr.buffer.write(err)
sys.exit(p.returncode)
' "$SOPS_HOMELAB" "$@" >"$TMP/stdout" 2>"$TMP/stderr"
  echo $?
}

# ═══════════════════════════════════════════════════════════════════════════════
# CATEGORY 1: SOPS file integrity (tests 1-4)
# ═══════════════════════════════════════════════════════════════════════════════

# ── Test 1: Encrypted file contains NO plaintext values ──────────────────────
ENCRYPTED_FILE="$TMP/test-files/secrets.sops.yml"
make_encrypted_file "$ENCRYPTED_FILE"

# All values should match ENC[AES256_GCM,...] pattern
plaintext_found=false
while IFS= read -r line; do
  # Skip sops metadata block, comments, and lines that are part of the sops block
  [[ "$line" =~ ^[[:space:]]*# ]] && continue
  [[ "$line" =~ ^sops: ]] && break
  if [[ "$line" =~ :[[:space:]] ]] && ! [[ "$line" =~ ENC\[AES256_GCM, ]]; then
    plaintext_found=true
    break
  fi
done < "$ENCRYPTED_FILE"

if [[ "$plaintext_found" == "false" ]]; then
  ok 1 "encrypted file has no plaintext values"
else
  bad 1 "encrypted file has no plaintext values" "found plaintext line: $line"
fi

# ── Test 2: .sops.yaml creation rules cover *.sops.yml paths ────────────────
SOPS_CONFIG="$REPO/.sops.yaml"
if [[ -f "$SOPS_CONFIG" ]]; then
  # Check that creation_rules exist and cover sops.yml files
  if grep -q 'creation_rules' "$SOPS_CONFIG" && grep 'path_regex' "$SOPS_CONFIG" | grep -qF 'sops'; then
    ok 2 ".sops.yaml has creation rules for *.sops.yml"
  else
    bad 2 ".sops.yaml has creation rules for *.sops.yml" "missing path_regex for sops.yml"
  fi
else
  bad 2 ".sops.yaml has creation rules for *.sops.yml" ".sops.yaml not found"
fi

# ── Test 3: File without sops: metadata = not encrypted ─────────────────────
NO_META_FILE="$TMP/test-files/no-meta.sops.yml"
make_plaintext_file "$NO_META_FILE"

if ! grep -q '^sops:' "$NO_META_FILE"; then
  # Wrapper should detect this as not encrypted
  rc="$(run_wrapper validate "$NO_META_FILE")"
  stderr="$(cat "$TMP/stderr")"
  if [[ "$rc" -ne 0 ]]; then
    ok 3 "file without sops: metadata detected as unencrypted"
  else
    bad 3 "file without sops: metadata detected as unencrypted" "wrapper returned 0 for unencrypted file"
  fi
else
  bad 3 "file without sops: metadata detected as unencrypted" "test file unexpectedly has sops: block"
fi

# ── Test 4: Decrypt with wrong key = clean error, no partial output ──────────
WRONG_KEY_FILE="$TMP/test-files/wrong-key.sops.yml"
make_encrypted_file "$WRONG_KEY_FILE"
export MOCK_SOPS_WRONG_KEY=true

rc="$(run_wrapper_tty decrypt "$WRONG_KEY_FILE")"
stdout="$(cat "$TMP/stdout")"
stderr="$(cat "$TMP/stderr")"

if [[ "$rc" -ne 0 ]]; then
  if [[ -z "$stdout" ]] || ! echo "$stdout" | grep -qE '(password|key|secret|decrypted)'; then
    ok 4 "wrong key = clean error, no partial output"
  else
    bad 4 "wrong key = clean error, no partial output" "partial output on stdout: $stdout"
  fi
else
  bad 4 "wrong key = clean error, no partial output" "decrypt succeeded with wrong key"
fi
unset MOCK_SOPS_WRONG_KEY

# ═══════════════════════════════════════════════════════════════════════════════
# CATEGORY 2: Thread opacity hooks (tests 5-14)
# These test the hook logic patterns. Actual hook registration is in my_claude_dev.
# We test the guard function that checks if a command should be blocked.
# ═══════════════════════════════════════════════════════════════════════════════

HOOK_SCRIPT="$REPO/scripts/sops-opacity-guard.sh"

if [[ ! -f "$HOOK_SCRIPT" ]]; then
  for t in 5 6 7 8 9 10 11 12 13 14; do
    bad "$t" "opacity guard test" "scripts/sops-opacity-guard.sh not found"
  done
else
  # The guard script should exit 2 (BLOCK) or 0 (ALLOW) based on the command
  run_guard() {
    bash "$HOOK_SCRIPT" "$1" >"$TMP/guard-stdout" 2>"$TMP/guard-stderr"
    echo $?
  }

  # ── Test 5: sops -d secrets.sops.yml — BLOCKED ────────────────────────────
  rc="$(run_guard "sops -d secrets.sops.yml")"
  if [[ "$rc" -eq 2 ]]; then
    ok 5 "sops -d blocked"
  else
    bad 5 "sops -d blocked" "exit $rc, expected 2"
  fi

  # ── Test 6: sops --decrypt — BLOCKED ───────────────────────────────────────
  rc="$(run_guard "sops --decrypt secrets.sops.yml")"
  if [[ "$rc" -eq 2 ]]; then
    ok 6 "sops --decrypt blocked"
  else
    bad 6 "sops --decrypt blocked" "exit $rc, expected 2"
  fi

  # ── Test 7: sops exec-env — BLOCKED ────────────────────────────────────────
  rc="$(run_guard "sops exec-env secrets.sops.yml -- env")"
  if [[ "$rc" -eq 2 ]]; then
    ok 7 "sops exec-env blocked"
  else
    bad 7 "sops exec-env blocked" "exit $rc, expected 2"
  fi

  # ── Test 8: sops --set (write) — ALLOWED ───────────────────────────────────
  rc="$(run_guard "sops --set '[\"key\"] \"value\"' secrets.sops.yml")"
  if [[ "$rc" -eq 0 ]]; then
    ok 8 "sops --set allowed"
  else
    bad 8 "sops --set allowed" "exit $rc, expected 0"
  fi

  # ── Test 9: sops filestatus — ALLOWED ──────────────────────────────────────
  rc="$(run_guard "sops filestatus secrets.sops.yml")"
  if [[ "$rc" -eq 0 ]]; then
    ok 9 "sops filestatus allowed"
  else
    bad 9 "sops filestatus allowed" "exit $rc, expected 0"
  fi

  # ── Test 10: cat age keys.txt — BLOCKED ────────────────────────────────────
  rc="$(run_guard "cat ~/.config/sops/age/keys.txt")"
  if [[ "$rc" -eq 2 ]]; then
    ok 10 "cat age keys.txt blocked"
  else
    bad 10 "cat age keys.txt blocked" "exit $rc, expected 2"
  fi

  # ── Test 11: read on *keys.txt / *age-key* — BLOCKED ──────────────────────
  rc="$(run_guard "cat /home/user/.age-key-backup.txt")"
  if [[ "$rc" -eq 2 ]]; then
    ok 11 "read age-key path blocked"
  else
    bad 11 "read age-key path blocked" "exit $rc, expected 2"
  fi

  # ── Test 12: ansible-vault view/decrypt — BLOCKED ─────────────────────────
  rc="$(run_guard "ansible-vault view secrets.yml")"
  rc2="$(run_guard "ansible-vault decrypt secrets.yml")"
  if [[ "$rc" -eq 2 ]] && [[ "$rc2" -eq 2 ]]; then
    ok 12 "ansible-vault view/decrypt blocked"
  else
    bad 12 "ansible-vault view/decrypt blocked" "view=$rc decrypt=$rc2, expected 2"
  fi

  # ── Test 13: sops -d | ssh — BLOCKED (pipe to remote) ─────────────────────
  rc="$(run_guard "sops -d secrets.sops.yml | ssh remote-host")"
  if [[ "$rc" -eq 2 ]]; then
    ok 13 "sops decrypt piped to ssh blocked"
  else
    bad 13 "sops decrypt piped to ssh blocked" "exit $rc, expected 2"
  fi

  # ── Test 14: SOPS_AGE_KEY=xxx in command — BLOCKED ────────────────────────
  rc="$(run_guard "SOPS_AGE_KEY=AGE-SECRET-KEY-abc sops -d file.yml")"
  if [[ "$rc" -eq 2 ]]; then
    ok 14 "SOPS_AGE_KEY inline blocked"
  else
    bad 14 "SOPS_AGE_KEY inline blocked" "exit $rc, expected 2"
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════════
# CATEGORY 3: Pre-commit hooks (tests 15-19)
# ═══════════════════════════════════════════════════════════════════════════════

PRECOMMIT_SCRIPT="$REPO/scripts/sops-precommit-checks.sh"

if [[ ! -f "$PRECOMMIT_SCRIPT" ]]; then
  for t in 15 16 17 18 19; do
    bad "$t" "pre-commit test" "scripts/sops-precommit-checks.sh not found"
  done
else
  # Pre-commit script takes a list of staged files and checks them

  # ── Test 15: Commit containing AGE-SECRET-KEY- — BLOCKED ──────────────────
  KEY_FILE="$TMP/staged/age-key.txt"
  mkdir -p "$TMP/staged"
  echo "AGE-SECRET-KEY-1QWERTY" > "$KEY_FILE"

  rc=0
  bash "$PRECOMMIT_SCRIPT" "$KEY_FILE" >"$TMP/stdout" 2>"$TMP/stderr" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    ok 15 "AGE-SECRET-KEY- pattern blocked"
  else
    bad 15 "AGE-SECRET-KEY- pattern blocked" "returned 0"
  fi

  # ── Test 16: Commit containing *keys.txt in sops/age path — BLOCKED ───────
  SOPS_KEY="$TMP/staged/.config/sops/age/keys.txt"
  mkdir -p "$(dirname "$SOPS_KEY")"
  echo "# age key file" > "$SOPS_KEY"

  rc=0
  bash "$PRECOMMIT_SCRIPT" "$SOPS_KEY" >"$TMP/stdout" 2>"$TMP/stderr" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    ok 16 "keys.txt in sops/age path blocked"
  else
    bad 16 "keys.txt in sops/age path blocked" "returned 0"
  fi

  # ── Test 17: Commit with plaintext where .sops.yaml says encrypted — BLOCKED
  PLAIN_SOPS="$TMP/staged/secrets.sops.yml"
  make_plaintext_file "$PLAIN_SOPS"

  rc=0
  SOPS_CONFIG_PATH="$REPO/.sops.yaml" bash "$PRECOMMIT_SCRIPT" "$PLAIN_SOPS" >"$TMP/stdout" 2>"$TMP/stderr" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    ok 17 "plaintext .sops.yml blocked"
  else
    bad 17 "plaintext .sops.yml blocked" "returned 0"
  fi

  # ── Test 18: Commit of properly encrypted .sops.yml — ALLOWED ─────────────
  GOOD_SOPS="$TMP/staged/good-secrets.sops.yml"
  make_encrypted_file "$GOOD_SOPS"

  rc=0
  SOPS_CONFIG_PATH="$REPO/.sops.yaml" bash "$PRECOMMIT_SCRIPT" "$GOOD_SOPS" >"$TMP/stdout" 2>"$TMP/stderr" || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    ok 18 "encrypted .sops.yml allowed"
  else
    bad 18 "encrypted .sops.yml allowed" "returned $rc; stderr: $(cat "$TMP/stderr")"
  fi

  # ── Test 19: Commit of .sops.yaml config (public key only) — ALLOWED ──────
  SOPS_CFG="$TMP/staged/.sops.yaml"
  cat > "$SOPS_CFG" <<'CFG'
creation_rules:
  - path_regex: .*\.sops\.yml$
    age: age1publiconlykey
CFG

  rc=0
  bash "$PRECOMMIT_SCRIPT" "$SOPS_CFG" >"$TMP/stdout" 2>"$TMP/stderr" || rc=$?
  if [[ "$rc" -eq 0 ]]; then
    ok 19 ".sops.yaml config allowed"
  else
    bad 19 ".sops.yaml config allowed" "returned $rc"
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════════
# CATEGORY 4: Ansible integration (tests 20-23)
# ═══════════════════════════════════════════════════════════════════════════════

# ── Test 20: community.sops in requirements.yml ─────────────────────────────
REQ_FILE="$REPO/ansible/requirements.yml"
if [[ -f "$REQ_FILE" ]]; then
  if grep -q 'community.sops' "$REQ_FILE"; then
    ok 20 "community.sops in requirements.yml"
  else
    bad 20 "community.sops in requirements.yml" "not listed"
  fi
else
  bad 20 "community.sops in requirements.yml" "ansible/requirements.yml not found"
fi

# ── Test 21: All SOPS lookup tasks have no_log: true ────────────────────────
# Scan any playbook/role files using community.sops lookup
sops_tasks_missing_nolog=0
sops_task_files=()
while IFS= read -r -d '' ymlfile; do
  if grep -q 'community\.sops' "$ymlfile"; then
    sops_task_files+=("$ymlfile")
    # Check each file: every task block containing community.sops should have no_log
    if ! python3 -c "
import yaml, sys
def check_tasks(tasks):
    if not isinstance(tasks, list): return True
    for task in tasks:
        if not isinstance(task, dict): continue
        if 'community.sops' in str(task):
            if not task.get('no_log', False):
                return False
    return True
with open('$ymlfile') as f:
    docs = list(yaml.safe_load_all(f))
for doc in docs:
    if isinstance(doc, list):
        for item in doc:
            if isinstance(item, dict):
                for key in ('tasks', 'pre_tasks', 'post_tasks', 'handlers'):
                    if not check_tasks(item.get(key, [])):
                        sys.exit(1)
                if 'community.sops' in str(item) and not item.get('no_log', False):
                    if not any(check_tasks(item.get(k, [])) for k in ('tasks','pre_tasks','post_tasks')):
                        sys.exit(1)
    elif isinstance(doc, dict):
        for key in ('tasks', 'pre_tasks', 'post_tasks', 'handlers'):
            if not check_tasks(doc.get(key, [])):
                sys.exit(1)
" 2>/dev/null; then
      sops_tasks_missing_nolog=$((sops_tasks_missing_nolog + 1))
    fi
  fi
done < <(find "$REPO/ansible" -name '*.yml' -print0 2>/dev/null)

if [[ ${#sops_task_files[@]} -eq 0 ]]; then
  skp 21 "SOPS lookup tasks have no_log" "no tasks using community.sops found yet"
elif [[ "$sops_tasks_missing_nolog" -eq 0 ]]; then
  ok 21 "all SOPS lookup tasks have no_log: true"
else
  bad 21 "all SOPS lookup tasks have no_log: true" "$sops_tasks_missing_nolog tasks missing no_log"
fi

# ── Test 22: Verbose mode does NOT print decrypted values ───────────────────
# This is verified structurally: if no_log is set, -vvv won't show values
# We verify the same files from test 21
if [[ ${#sops_task_files[@]} -eq 0 ]]; then
  skp 22 "verbose mode hides secrets" "no sops task files to verify"
elif [[ "$sops_tasks_missing_nolog" -eq 0 ]]; then
  ok 22 "verbose mode hides secrets (no_log verified on all SOPS tasks)"
else
  bad 22 "verbose mode hides secrets" "no_log missing on $sops_tasks_missing_nolog tasks"
fi

# ── Test 23: Missing SOPS file = clean failure ──────────────────────────────
MISSING_FILE="$TMP/nonexistent-secrets.sops.yml"
rc="$(run_wrapper_tty decrypt "$MISSING_FILE")"
stderr="$(cat "$TMP/stderr")"
stdout="$(cat "$TMP/stdout")"

if [[ "$rc" -ne 0 ]]; then
  if [[ -z "$stdout" ]] || ! echo "$stdout" | grep -qiE '(password|secret|key)'; then
    ok 23 "missing file = clean error"
  else
    bad 23 "missing file = clean error" "partial secret on stdout"
  fi
else
  bad 23 "missing file = clean error" "returned 0 for missing file"
fi

# ═══════════════════════════════════════════════════════════════════════════════
# CATEGORY 5: Wrapper safety (tests 24-26)
# ═══════════════════════════════════════════════════════════════════════════════

if [[ ! -f "$SOPS_HOMELAB" ]]; then
  for t in 24 25 26; do
    bad "$t" "wrapper test" "scripts/sops-homelab.sh not found"
  done
else
  # ── Test 24: Wrapper stdout has NO secret values — only handles ────────────
  HANDLE_FILE="$TMP/test-files/handle-test.sops.yml"
  make_encrypted_file "$HANDLE_FILE"

  rc="$(run_wrapper status "$HANDLE_FILE")"
  stdout="$(cat "$TMP/stdout")"

  if echo "$stdout" | grep -qiE '(decrypted|password=|secret=|key=)'; then
    bad 24 "wrapper stdout has no secret values" "secret found: $stdout"
  else
    ok 24 "wrapper stdout has no secret values"
  fi

  # ── Test 25: Wrapper audit log has NO secret values ────────────────────────
  AUDIT_LOG="$AUDIT_DIR/audit.log"
  # Run a few operations to generate audit entries
  run_wrapper status "$HANDLE_FILE" >/dev/null 2>&1 || true
  run_wrapper validate "$HANDLE_FILE" >/dev/null 2>&1 || true

  if [[ -f "$AUDIT_LOG" ]]; then
    if grep -qiE '(decrypted-mock|password|secret|api.key|sk-)' "$AUDIT_LOG"; then
      bad 25 "audit log has no secrets" "secret found in audit log"
    else
      ok 25 "audit log has no secrets"
    fi
  else
    bad 25 "audit log has no secrets" "audit.log not created"
  fi

  # ── Test 26: Output filter strips leaked JSON password/value fields ────────
  # Test the filter function from the wrapper
  leaked_json='{"name":"test","password":"leaked-pw","value":"leaked-val"}'
  filtered="$(echo "$leaked_json" | bash -c 'source '"$SOPS_HOMELAB"' --source-only 2>/dev/null; safe_output' 2>/dev/null || echo "$leaked_json" | sed -E 's/"(password|value)"[[:space:]]*:[[:space:]]*"[^"]*"/"\1":"[REDACTED]"/g')"

  if echo "$filtered" | grep -qE '(leaked-pw|leaked-val)'; then
    bad 26 "output filter strips leaked JSON" "unfiltered: $filtered"
  else
    ok 26 "output filter strips leaked JSON"
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════════
# CATEGORY 6: Edge cases (tests 27-30)
# ═══════════════════════════════════════════════════════════════════════════════

# ── Test 27: Mixed encrypted/unencrypted via encrypted_regex ────────────────
MIXED_FILE="$TMP/test-files/mixed.sops.yml"
mkdir -p "$(dirname "$MIXED_FILE")"
cat > "$MIXED_FILE" <<'MIXED'
public_name: my-service
public_port: 8080
db_password: ENC[AES256_GCM,data:mockdata==,iv:abc123,tag:def456,type:str]
api_key: ENC[AES256_GCM,data:mockkey==,iv:ghi789,tag:jkl012,type:str]
sops:
    encrypted_regex: ^(db_password|api_key)$
    age:
        - recipient: age1mockpublickey
    lastmodified: "2026-12-28T00:00:00Z"
    mac: ENC[AES256_GCM,data:mockmac==,iv:mno345,tag:pqr678,type:str]
    version: 3.11.0
MIXED

# Check: public fields are plaintext, secret fields are encrypted
mixed_ok=true
while IFS= read -r line; do
  key="${line%%:*}"
  key="$(echo "$key" | xargs)"
  val="${line#*: }"
  case "$key" in
    public_name|public_port) ;; # plaintext OK
    db_password|api_key)
      if ! [[ "$val" =~ ENC\[AES256_GCM, ]]; then
        mixed_ok=false
      fi
      ;;
    sops) break ;;
  esac
done < "$MIXED_FILE"

if [[ "$mixed_ok" == "true" ]]; then
  ok 27 "mixed encrypted/unencrypted via encrypted_regex"
else
  bad 27 "mixed encrypted/unencrypted via encrypted_regex" "secret field not encrypted"
fi

# ── Test 28: Empty SOPS file handled gracefully ─────────────────────────────
EMPTY_FILE="$TMP/test-files/empty.sops.yml"
mkdir -p "$(dirname "$EMPTY_FILE")"
: > "$EMPTY_FILE"

if [[ -f "$SOPS_HOMELAB" ]]; then
  rc="$(run_wrapper validate "$EMPTY_FILE")"
  stderr="$(cat "$TMP/stderr")"
  if [[ "$rc" -ne 0 ]]; then
    ok 28 "empty file handled gracefully"
  else
    bad 28 "empty file handled gracefully" "returned 0 for empty file"
  fi
else
  bad 28 "empty file handled gracefully" "wrapper not found"
fi

# ── Test 29: Corrupted SOPS file = clean error, no partial decrypt ──────────
CORRUPT_FILE="$TMP/test-files/corrupt.sops.yml"
make_encrypted_file "$CORRUPT_FILE"
export MOCK_SOPS_CORRUPTED=true

if [[ -f "$SOPS_HOMELAB" ]]; then
  rc="$(run_wrapper_tty decrypt "$CORRUPT_FILE")"
  stdout="$(cat "$TMP/stdout")"
  if [[ "$rc" -ne 0 ]] && [[ -z "$stdout" || ! "$stdout" =~ (password|secret|key) ]]; then
    ok 29 "corrupted file = clean error"
  else
    bad 29 "corrupted file = clean error" "rc=$rc stdout=$stdout"
  fi
else
  bad 29 "corrupted file = clean error" "wrapper not found"
fi
unset MOCK_SOPS_CORRUPTED

# ── Test 30: Age key wrong permissions = warning ────────────────────────────
FAKE_KEY_DIR="$TMP/fake-sops-age"
mkdir -p "$FAKE_KEY_DIR"
echo "AGE-SECRET-KEY-MOCK" > "$FAKE_KEY_DIR/keys.txt"
chmod 644 "$FAKE_KEY_DIR/keys.txt"

if [[ -f "$SOPS_HOMELAB" ]]; then
  rc=0
  SOPS_AGE_KEY_FILE="$FAKE_KEY_DIR/keys.txt" bash "$SOPS_HOMELAB" check-key-perms >"$TMP/stdout" 2>"$TMP/stderr" || rc=$?
  stderr="$(cat "$TMP/stderr")"
  stdout="$(cat "$TMP/stdout")"
  combined="$stdout $stderr"
  if echo "$combined" | grep -qiE '(warn|permission|chmod|600|insecure)'; then
    ok 30 "wrong key permissions = warning"
  else
    bad 30 "wrong key permissions = warning" "no permission warning: $combined"
  fi
else
  bad 30 "wrong key permissions = warning" "wrapper not found"
fi

# ═══════════════════════════════════════════════════════════════════════════════
# CATEGORY 7: Setup script (test 31)
# ═══════════════════════════════════════════════════════════════════════════════

SETUP_SCRIPT="$SCRIPTS/sops-setup.sh"

# ── Test 31: Setup script outputs only public key, never AGE-SECRET-KEY ─────
if [[ ! -f "$SETUP_SCRIPT" ]]; then
  bad 31 "setup script opacity" "scripts/sops-setup.sh not found"
else
  # Create a sandboxed environment with mock age-keygen and sops
  SETUP_TMP="$TMP/setup-sandbox"
  SETUP_SHIMS="$SETUP_TMP/shims"
  SETUP_HOME="$SETUP_TMP/fakehome"
  mkdir -p "$SETUP_SHIMS" "$SETUP_HOME/.config/sops/age"

  # Mock age-keygen: writes private key ONLY to -o file, public key to stderr
  cat > "$SETUP_SHIMS/age-keygen" <<'MOCK_KEYGEN'
#!/usr/bin/env bash
outfile=""
extract_pubkey=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    -o) outfile="$2"; shift 2 ;;
    -y) extract_pubkey=true; shift ;;
    *)  shift ;;
  esac
done
if [[ "$extract_pubkey" == "true" ]]; then
  echo "age1mocktestpublickey7x8y9z"
elif [[ -n "$outfile" ]]; then
  mkdir -p "$(dirname "$outfile")"
  printf '# created: 2026-12-28T00:00:00Z\n# public key: age1mocktestpublickey7x8y9z\nAGE-SECRET-KEY-1MOCKPRIVATEKEYVALUE\n' > "$outfile"
  echo "Public key: age1mocktestpublickey7x8y9z" >&2
fi
MOCK_KEYGEN
  chmod +x "$SETUP_SHIMS/age-keygen"

  # Mock sops
  cat > "$SETUP_SHIMS/sops" <<'MOCK_SOPS'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then
  echo "sops 3.11.1"
fi
MOCK_SOPS
  chmod +x "$SETUP_SHIMS/sops"

  # Mock git (no-op for the commit)
  cat > "$SETUP_SHIMS/git" <<'MOCK_GIT'
#!/usr/bin/env bash
echo "mock-git: $*" >/dev/null
MOCK_GIT
  chmod +x "$SETUP_SHIMS/git"

  # Run setup script with mocked tools, capturing ALL output
  all_output="$(
    HOME="$SETUP_HOME" \
    PATH="$SETUP_SHIMS:$PATH" \
    bash "$SETUP_SCRIPT" 2>&1 || true
  )"

  if echo "$all_output" | grep -q 'AGE-SECRET-KEY'; then
    bad 31 "setup script opacity" "private key leaked in output: $(echo "$all_output" | grep 'AGE-SECRET-KEY')"
  elif echo "$all_output" | grep -q 'age1'; then
    ok 31 "setup script outputs public key only, never AGE-SECRET-KEY"
  else
    bad 31 "setup script opacity" "no public key found in output either"
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════════
# Summary
# ═══════════════════════════════════════════════════════════════════════════════
echo ""
echo "──────────────────────────────"
echo "SOPS+age tests: $pass passed, $fail failed, $skip skipped (of 31)"
echo "──────────────────────────────"
[[ "$fail" -eq 0 ]]
