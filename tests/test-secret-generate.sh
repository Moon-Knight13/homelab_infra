#!/usr/bin/env bash
# Tests for sops-homelab.sh generate command and TTY gates.
# Uses a throwaway age key and throwaway SOPS files in a temp directory.
# Never touches real keys or secrets.
#
# Usage: bash tests/test-secret-generate.sh
# Exit: 0 all pass, 1 otherwise.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(dirname "$HERE")"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0

ok()  { echo "PASS [$1] $2"; pass=$((pass + 1)); }
bad() { echo "FAIL [$1] $2: $3"; fail=$((fail + 1)); }

SOPS_HOMELAB="$REPO/scripts/sops-homelab.sh"
AUDIT_DIR="$TMP/audit"
mkdir -p "$AUDIT_DIR"
export SOPS_HOMELAB_AUDIT_DIR="$AUDIT_DIR"

# ── Throwaway age key ──────────────────────────────────────────────────────
AGE_KEY_DIR="$TMP/age"
mkdir -p "$AGE_KEY_DIR"
age-keygen -o "$AGE_KEY_DIR/keys.txt" 2>"$TMP/keygen-out"
chmod 600 "$AGE_KEY_DIR/keys.txt"
AGE_PUB="$(grep -i 'public key:' "$TMP/keygen-out" | sed 's/.*[Pp]ublic key: //')"
export SOPS_AGE_KEY_FILE="$AGE_KEY_DIR/keys.txt"

# SOPS config pointing at throwaway key
WORK="$TMP/work"
mkdir -p "$WORK/ansible/inventory/group_vars"

cat > "$WORK/.sops.yaml" <<EOF
creation_rules:
  - path_regex: .*\.sops\.yml$
    age: $AGE_PUB
EOF

cd "$WORK" || exit 1

# Helper
run() {
  "$SOPS_HOMELAB" "$@" >"$TMP/stdout" 2>"$TMP/stderr"
  echo $?
}

# ═════════════════════════════════════════════════════════════════════════════
# TEST 1: generate creates encrypted file with secret name, no plaintext value
# ═════════════════════════════════════════════════════════════════════════════
SOPS_FILE="$WORK/ansible/inventory/group_vars/server.sops.yml"
rc="$(run generate test_db_password --file "$SOPS_FILE")"
stdout="$(cat "$TMP/stdout")"
stderr="$(cat "$TMP/stderr")"

if [[ "$rc" -eq 0 ]]; then
  # File must exist and be encrypted
  if [[ -f "$SOPS_FILE" ]] && grep -q '^sops:' "$SOPS_FILE" && grep -q 'test_db_password:' "$SOPS_FILE"; then
    # Encrypted file must have ENC[] value, not plaintext
    val_line="$(grep '^test_db_password:' "$SOPS_FILE")"
    if [[ "$val_line" =~ ENC\[AES256_GCM, ]]; then
      ok 1 "generate creates encrypted file with secret name"
    else
      bad 1 "generate creates encrypted file" "value not encrypted: $val_line"
    fi
  else
    bad 1 "generate creates encrypted file" "file missing or not encrypted"
  fi
else
  bad 1 "generate creates encrypted file" "exit $rc: $stderr"
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 2: stdout and stderr contain no secret value
# ═════════════════════════════════════════════════════════════════════════════
# Decrypt to get the actual value
actual_value="$(sops -d "$SOPS_FILE" 2>/dev/null | grep 'test_db_password:' | sed 's/test_db_password: *//' | tr -d '"')"

if [[ -n "$actual_value" ]]; then
  if ! echo "$stdout" | grep -qF "$actual_value" && ! echo "$stderr" | grep -qF "$actual_value"; then
    ok 2 "stdout/stderr do not contain secret value"
  else
    bad 2 "stdout/stderr leak" "value found in output"
  fi
else
  bad 2 "stdout/stderr leak check" "could not decrypt to verify"
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 3: trace output (set -x) does not contain secret value
# ═════════════════════════════════════════════════════════════════════════════
TRACE_FILE="$WORK/ansible/inventory/group_vars/trace-test.sops.yml"
trace_out="$(bash -x "$SOPS_HOMELAB" generate trace_secret --file "$TRACE_FILE" 2>&1)"

if [[ -f "$TRACE_FILE" ]]; then
  trace_value="$(sops -d "$TRACE_FILE" 2>/dev/null | grep 'trace_secret:' | sed 's/trace_secret: *//' | tr -d '"')"
  if [[ -n "$trace_value" ]] && ! echo "$trace_out" | grep -qF "$trace_value"; then
    ok 3 "trace output does not contain secret value"
  elif [[ -z "$trace_value" ]]; then
    bad 3 "trace leak check" "could not decrypt to verify"
  else
    bad 3 "trace leak check" "value found in trace output"
  fi
else
  bad 3 "trace leak check" "file not created"
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 4: refuses overwrite without --rotate
# ═════════════════════════════════════════════════════════════════════════════
rc="$(run generate test_db_password --file "$SOPS_FILE")"
stderr="$(cat "$TMP/stderr")"

if [[ "$rc" -ne 0 ]] && echo "$stderr" | grep -q 'already exists'; then
  ok 4 "refuses overwrite without --rotate"
else
  bad 4 "refuses overwrite" "exit $rc: $stderr"
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 5: --rotate changes the value
# ═════════════════════════════════════════════════════════════════════════════
old_value="$(sops -d "$SOPS_FILE" 2>/dev/null | grep 'test_db_password:' | sed 's/test_db_password: *//' | tr -d '"')"
rc="$(run generate test_db_password --file "$SOPS_FILE" --rotate)"

if [[ "$rc" -eq 0 ]]; then
  new_value="$(sops -d "$SOPS_FILE" 2>/dev/null | grep 'test_db_password:' | sed 's/test_db_password: *//' | tr -d '"')"
  if [[ "$new_value" != "$old_value" ]] && [[ -n "$new_value" ]]; then
    ok 5 "--rotate changes the value"
  else
    bad 5 "--rotate changes value" "old=$old_value new=$new_value"
  fi
else
  bad 5 "--rotate" "exit $rc"
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 6: show refuses without TTY
# ═════════════════════════════════════════════════════════════════════════════
rc=0
"$SOPS_HOMELAB" show all "$SOPS_FILE" >"$TMP/stdout" 2>"$TMP/stderr" || rc=$?
stderr="$(cat "$TMP/stderr")"

if [[ "$rc" -ne 0 ]] && echo "$stderr" | grep -q 'interactive terminal'; then
  ok 6 "show refuses without TTY"
else
  bad 6 "show TTY gate" "exit $rc: $stderr"
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 7: decrypt refuses without TTY
# ═════════════════════════════════════════════════════════════════════════════
rc=0
"$SOPS_HOMELAB" decrypt "$SOPS_FILE" >"$TMP/stdout" 2>"$TMP/stderr" || rc=$?
stderr="$(cat "$TMP/stderr")"

if [[ "$rc" -ne 0 ]] && echo "$stderr" | grep -q 'interactive terminal'; then
  ok 7 "decrypt refuses without TTY"
else
  bad 7 "decrypt TTY gate" "exit $rc: $stderr"
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 8: edit refuses without TTY
# ═════════════════════════════════════════════════════════════════════════════
rc=0
"$SOPS_HOMELAB" edit "$SOPS_FILE" >"$TMP/stdout" 2>"$TMP/stderr" || rc=$?
stderr="$(cat "$TMP/stderr")"

if [[ "$rc" -ne 0 ]] && echo "$stderr" | grep -q 'interactive terminal'; then
  ok 8 "edit refuses without TTY"
else
  bad 8 "edit TTY gate" "exit $rc: $stderr"
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 9: generate with --type token produces hex
# ═════════════════════════════════════════════════════════════════════════════
TOKEN_FILE="$WORK/ansible/inventory/group_vars/token-test.sops.yml"
rc="$(run generate api_token --file "$TOKEN_FILE" --type token --length 16)"

if [[ "$rc" -eq 0 ]]; then
  token_val="$(sops -d "$TOKEN_FILE" 2>/dev/null | grep 'api_token:' | sed 's/api_token: *//' | tr -d '"')"
  if [[ "$token_val" =~ ^[0-9a-f]{32}$ ]]; then
    ok 9 "generate --type token produces hex"
  else
    bad 9 "token type" "not 32 hex chars: $token_val"
  fi
else
  bad 9 "token type" "exit $rc"
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 10: generate with --type diceware produces passphrase
# ═════════════════════════════════════════════════════════════════════════════
DICE_FILE="$WORK/ansible/inventory/group_vars/dice-test.sops.yml"
rc="$(run generate console_pass --file "$DICE_FILE" --type diceware)"

if [[ "$rc" -eq 0 ]]; then
  dice_val="$(sops -d "$DICE_FILE" 2>/dev/null | grep 'console_pass:' | sed 's/console_pass: *//' | tr -d '"')"
  # Diceware: multiple capitalized words with separators
  if [[ ${#dice_val} -ge 15 ]]; then
    ok 10 "generate --type diceware produces passphrase"
  else
    bad 10 "diceware type" "too short: $dice_val"
  fi
else
  stderr="$(cat "$TMP/stderr")"
  bad 10 "diceware type" "exit $rc: $stderr"
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 11: invalid secret name rejected
# ═════════════════════════════════════════════════════════════════════════════
rc="$(run generate "bad-name!" --file "$SOPS_FILE")"
stderr="$(cat "$TMP/stderr")"

if [[ "$rc" -ne 0 ]] && echo "$stderr" | grep -q 'secret name must match'; then
  ok 11 "invalid secret name rejected"
else
  bad 11 "name validation" "exit $rc: $stderr"
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 12: generate adds to existing encrypted file without losing other keys
# ═════════════════════════════════════════════════════════════════════════════
rc="$(run generate extra_api_key --file "$SOPS_FILE" --type token --length 16)"

if [[ "$rc" -eq 0 ]]; then
  decrypted="$(sops -d "$SOPS_FILE" 2>/dev/null)"
  has_original="$(echo "$decrypted" | grep -c 'test_db_password:')"
  has_new="$(echo "$decrypted" | grep -c 'extra_api_key:')"
  if [[ "$has_original" -ge 1 ]] && [[ "$has_new" -ge 1 ]]; then
    ok 12 "generate adds to existing file without losing other keys"
  else
    bad 12 "preserve existing keys" "original=$has_original new=$has_new"
  fi
else
  bad 12 "add to existing" "exit $rc"
fi

# ═════════════════════════════════════════════════════════════════════════════
# TEST 13: multi-line values and multiple keys preserved after generate+rotate
# ═════════════════════════════════════════════════════════════════════════════
MULTI_FILE="$WORK/ansible/inventory/group_vars/multi-test.sops.yml"

# Create a file with a multi-line value and several keys via Python+sops pipe
bash -c '
python3 -I -c "
import yaml, subprocess, os, sys
data = {
    \"db_password\": \"original_pw\",
    \"ssl_cert\": \"-----BEGIN CERTIFICATE-----\nMIIC+zCCAeOgAwIBAgIJALF\nHNPbkCFpoMA0G\n-----END CERTIFICATE-----\n\",
    \"api_key\": \"hex_token_abc123\",
}
text = yaml.dump(data, default_flow_style=False, sort_keys=False)
abs_t = os.path.abspath(sys.argv[1])
cfg = None
d = os.path.dirname(abs_t)
while d != os.path.dirname(d):
    c = os.path.join(d, \".sops.yaml\")
    if os.path.isfile(c):
        cfg = c; break
    d = os.path.dirname(d)
cmd = [\"sops\", \"-e\", \"--filename-override\", abs_t, \"--input-type\", \"yaml\", \"--output-type\", \"yaml\"]
if cfg: cmd += [\"--config\", cfg]
cmd.append(\"/dev/stdin\")
r = subprocess.run(cmd, input=text, capture_output=True, text=True)
if r.returncode != 0:
    print(r.stderr, file=sys.stderr); sys.exit(1)
os.makedirs(os.path.dirname(abs_t), exist_ok=True)
with open(abs_t, \"w\") as f: f.write(r.stdout)
" "'"$MULTI_FILE"'"
'

if [[ -f "$MULTI_FILE" ]]; then
  # Add a new key
  rc="$(run generate new_secret --file "$MULTI_FILE" --type token --length 16)"
  if [[ "$rc" -eq 0 ]]; then
    decrypted="$(sops -d "$MULTI_FILE" 2>/dev/null)"
    has_db="$(echo "$decrypted" | grep -c 'db_password: original_pw')"
    has_cert="$(echo "$decrypted" | grep -c 'BEGIN CERTIFICATE')"
    has_api="$(echo "$decrypted" | grep -c 'api_key: hex_token_abc123')"
    has_new="$(echo "$decrypted" | grep -c 'new_secret:')"
    if [[ "$has_db" -ge 1 ]] && [[ "$has_cert" -ge 1 ]] && [[ "$has_api" -ge 1 ]] && [[ "$has_new" -ge 1 ]]; then
      # Now rotate an existing key and re-check
      rc2="$(run generate db_password --file "$MULTI_FILE" --rotate)"
      if [[ "$rc2" -eq 0 ]]; then
        dec2="$(sops -d "$MULTI_FILE" 2>/dev/null)"
        cert_ok="$(echo "$dec2" | grep -c 'BEGIN CERTIFICATE')"
        api_ok="$(echo "$dec2" | grep -c 'api_key: hex_token_abc123')"
        new_ok="$(echo "$dec2" | grep -c 'new_secret:')"
        db_changed="$(echo "$dec2" | grep 'db_password:' | grep -cv 'original_pw')"
        if [[ "$cert_ok" -ge 1 ]] && [[ "$api_ok" -ge 1 ]] && [[ "$new_ok" -ge 1 ]] && [[ "$db_changed" -ge 1 ]]; then
          ok 13 "multi-line values and multiple keys preserved after generate+rotate"
        else
          bad 13 "multi-line preservation after rotate" "cert=$cert_ok api=$api_ok new=$new_ok db_changed=$db_changed"
        fi
      else
        bad 13 "multi-line preservation" "rotate failed: $rc2"
      fi
    else
      bad 13 "multi-line preservation" "db=$has_db cert=$has_cert api=$has_api new=$has_new"
    fi
  else
    bad 13 "multi-line preservation" "generate exit $rc"
  fi
else
  bad 13 "multi-line preservation" "seed file not created"
fi

# ═════════════════════════════════════════════════════════════════════════════
# Summary
# ═════════════════════════════════════════════════════════════════════════════
echo ""
echo "──────────────────────────────"
echo "Secret generate tests: $pass passed, $fail failed (of 13)"
echo "──────────────────────────────"
[[ "$fail" -eq 0 ]]
