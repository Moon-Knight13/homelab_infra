#!/usr/bin/env bash
# Audit: tasks using SOPS-managed variables must have no_log: true.
#
# Checks:
# 1. Real playbooks/roles: no unguarded SOPS variable usage
# 2. Deliberately bad fixture IS caught
#
# Usage: bash tests/test-nolog-audit.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(dirname "$HERE")"

pass=0
fail=0

ok()  { echo "PASS [$1] $2"; pass=$((pass + 1)); }
bad() { echo "FAIL [$1] $2: $3"; fail=$((fail + 1)); }

# ── Extract SOPS key names (encrypted names only, never values) ──────────
SOPS_FILE="$REPO/ansible/inventory/group_vars/server.sops.yml"
sops_key_args=()
if [[ -f "$SOPS_FILE" ]]; then
  while IFS= read -r line; do
    [[ "$line" =~ ^sops: ]] && break
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    if [[ "$line" =~ ^([a-zA-Z_][a-zA-Z0-9_]*):[[:space:]] ]]; then
      sops_key_args+=("${BASH_REMATCH[1]}")
    fi
  done < "$SOPS_FILE"
fi

# Also add mapped names from role defaults (vault_* references)
while IFS= read -r line; do
  if [[ "$line" =~ \{\{[[:space:]]*(vault_[a-zA-Z0-9_]+) ]]; then
    sops_key_args+=("${BASH_REMATCH[1]}")
  fi
done < <(grep -rh 'vault_' "$REPO/ansible/roles/"*/defaults/main.yml 2>/dev/null || true)

# Deduplicate
mapfile -t sops_keys < <(printf '%s\n' "${sops_key_args[@]}" | sort -u)

# ── Python auditor: parse YAML tasks, check no_log on tasks using keys ───
audit_file() {
  local target="$1"
  python3 -I - "$target" "${sops_keys[@]}" <<'PYEOF'
import sys, re
try:
    import yaml
except ImportError:
    sys.exit(0)  # skip if no PyYAML

target = sys.argv[1]
keys = set(sys.argv[2:])
pattern = re.compile(r'\{\{\s*(' + '|'.join(re.escape(k) for k in keys) + r')[\s\|}\.]')

violations = []

def check_tasks(tasks, path):
    if not isinstance(tasks, list):
        return
    for i, task in enumerate(tasks):
        if not isinstance(task, dict):
            continue
        task_str = str(task)
        for key in keys:
            if pattern.search(task_str):
                if not task.get('no_log', False):
                    name = task.get('name', f'task #{i}')
                    violations.append(f"{path}: '{name}' uses SOPS var without no_log")
                break
        # Check block/rescue/always
        for section in ('block', 'rescue', 'always'):
            check_tasks(task.get(section, []), path)

with open(target) as f:
    docs = list(yaml.safe_load_all(f))

for doc in docs:
    if isinstance(doc, list):
        check_tasks(doc, target)
    elif isinstance(doc, dict):
        for section in ('tasks', 'pre_tasks', 'post_tasks', 'handlers'):
            check_tasks(doc.get(section, []), target)
        # Roles are not checked (they have their own files)

for v in violations:
    print(v)
sys.exit(len(violations))
PYEOF
}

# ── Test 1: Real playbooks/roles ─────────────────────────────────────────
total_violations=0
all_detail=""

while IFS= read -r ymlfile; do
  # Skip test fixtures and defaults
  [[ "$ymlfile" == *fixtures* ]] && continue
  [[ "$ymlfile" == */defaults/* ]] && continue

  detail="$(audit_file "$ymlfile" 2>&1)" || {
    total_violations=$((total_violations + $?))
    all_detail+="$detail"$'\n'
  }
done < <(find "$REPO/ansible" -name '*.yml' -not -path '*/.git/*' 2>/dev/null)

if [[ "$total_violations" -eq 0 ]]; then
  ok 1 "real playbooks: no unguarded SOPS variable usage"
else
  bad 1 "unguarded SOPS variable usage" "${total_violations} violation(s): $all_detail"
fi

# ── Test 2: Bad fixture MUST be caught ───────────────────────────────────
BAD_FIXTURE="$REPO/tests/fixtures/bad-nolog-playbook.yml"
if [[ -f "$BAD_FIXTURE" ]]; then
  fixture_detail="$(audit_file "$BAD_FIXTURE" 2>&1)"
  fixture_rc=$?
  if [[ "$fixture_rc" -gt 0 ]]; then
    ok 2 "bad fixture correctly caught: $fixture_detail"
  else
    bad 2 "bad fixture detection" "audit did not catch missing no_log"
  fi
else
  bad 2 "bad fixture detection" "fixture not found"
fi

echo ""
echo "──────────────────────────────"
echo "no_log audit: $pass passed, $fail failed (of 2)"
echo "──────────────────────────────"
[[ "$fail" -eq 0 ]]
