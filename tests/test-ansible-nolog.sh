#!/usr/bin/env bash
# Test: Ansible playbook loads generated secrets and no_log prevents leaking.
# Uses a throwaway age key and localhost connection (no real hosts).
#
# Verifies the secret value is absent from:
#   - Normal output
#   - --diff output
#   - -vvv output
#
# Usage: bash tests/test-ansible-nolog.sh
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
skp() { echo "SKIP [$1] $2: $3"; pass=$((pass + 1)); }

# ── Check ansible is available ─────────────────────────────────────────────
if ! command -v ansible-playbook &>/dev/null; then
  echo "SKIP: ansible-playbook not found — skipping Ansible no_log tests"
  exit 0
fi

if ! ansible-galaxy collection list community.sops 2>/dev/null | grep -q community.sops; then
  echo "SKIP: community.sops collection not installed — skipping"
  exit 0
fi

# ── Throwaway age key ──────────────────────────────────────────────────────
AGE_DIR="$TMP/age"
mkdir -p "$AGE_DIR"
age-keygen -o "$AGE_DIR/keys.txt" 2>"$TMP/kout"
chmod 600 "$AGE_DIR/keys.txt"
AGE_PUB="$(grep -i 'public key:' "$TMP/kout" | sed 's/.*[Pp]ublic key: //')"
export SOPS_AGE_KEY_FILE="$AGE_DIR/keys.txt"

# ── Build test workspace ──────────────────────────────────────────────────
WORK="$TMP/work"
mkdir -p "$WORK/group_vars"

cat > "$WORK/.sops.yaml" <<EOF
creation_rules:
  - path_regex: .*\.sops\.yml\$
    age: $AGE_PUB
EOF

# Generate a secret with a known marker we can grep for
export SOPS_HOMELAB_AUDIT_DIR="$TMP/audit"
export SOPS_HOMELAB_ALLOW_NO_TTY=true
mkdir -p "$TMP/audit"
cd "$WORK" || exit 1

"$REPO/scripts/sops-homelab.sh" generate test_ansible_secret \
  --file "$WORK/group_vars/secrets.sops.yml" \
  --type token --length 32 >/dev/null 2>&1

# Get the actual value for grepping
ACTUAL_VALUE="$(sops -d "$WORK/group_vars/secrets.sops.yml" 2>/dev/null | grep 'test_ansible_secret:' | sed 's/test_ansible_secret: *//' | tr -d '"')"

if [[ -z "$ACTUAL_VALUE" ]]; then
  echo "FAIL: could not generate or decrypt test secret"
  exit 1
fi

# ── Write test playbook ───────────────────────────────────────────────────
cat > "$WORK/test-playbook.yml" <<'PLAYBOOK'
---
- name: Test no_log with SOPS secrets
  hosts: localhost
  connection: local
  gather_facts: false
  tasks:
    - name: Load SOPS secrets
      community.sops.load_vars:
        file: "{{ playbook_dir }}/group_vars/secrets.sops.yml"
      no_log: true

    - name: Use secret in a template (no_log)
      ansible.builtin.template:
        src: "{{ playbook_dir }}/test.conf.j2"
        dest: "{{ playbook_dir }}/test.conf"
        mode: "0600"
      no_log: true

    - name: Verify secret was written
      ansible.builtin.command:
        cmd: wc -c {{ playbook_dir }}/test.conf
      register: wc_result
      changed_when: false

    - name: Report length only
      ansible.builtin.debug:
        msg: "Config file length: {{ wc_result.stdout }}"
PLAYBOOK

cat > "$WORK/test.conf.j2" <<'TEMPLATE'
# Test config
db_connection_string=postgresql://app:{{ test_ansible_secret }}@localhost/db
TEMPLATE

# ── Test 1: Normal output ─────────────────────────────────────────────────
normal_out="$(ansible-playbook "$WORK/test-playbook.yml" 2>&1 || true)"
if echo "$normal_out" | grep -qF "$ACTUAL_VALUE"; then
  bad 1 "normal output hides secret" "value found in ansible output"
else
  ok 1 "normal output hides secret"
fi

# ── Test 2: --diff output ─────────────────────────────────────────────────
rm -f "$WORK/test.conf"
diff_out="$(ansible-playbook "$WORK/test-playbook.yml" --diff 2>&1 || true)"
if echo "$diff_out" | grep -qF "$ACTUAL_VALUE"; then
  bad 2 "--diff output hides secret" "value found in --diff output"
else
  ok 2 "--diff output hides secret"
fi

# ── Test 3: -vvv output ───────────────────────────────────────────────────
rm -f "$WORK/test.conf"
vvv_out="$(ansible-playbook "$WORK/test-playbook.yml" -vvv 2>&1 || true)"
if echo "$vvv_out" | grep -qF "$ACTUAL_VALUE"; then
  bad 3 "-vvv output hides secret" "value found in -vvv output"
else
  ok 3 "-vvv output hides secret"
fi

# ── Test 4: ANSIBLE_DEBUG=1 output ────────────────────────────────────────
rm -f "$WORK/test.conf"
debug_out="$(ANSIBLE_DEBUG=1 ansible-playbook "$WORK/test-playbook.yml" 2>&1 || true)"
if echo "$debug_out" | grep -qF "$ACTUAL_VALUE"; then
  bad 4 "ANSIBLE_DEBUG=1 hides secret" "value found in debug output"
else
  ok 4 "ANSIBLE_DEBUG=1 hides secret"
fi

# ═════════════════════════════════════════════════════════════════════════════
# Summary
# ═════════════════════════════════════════════════════════════════════════════
echo ""
echo "──────────────────────────────"
echo "Ansible no_log tests: $pass passed, $fail failed (of 4)"
echo "──────────────────────────────"
[[ "$fail" -eq 0 ]]
