#!/usr/bin/env bash
# Test the coolify-backup.sh script with throwaway Postgres containers.
# Requires: docker. Excluded from CI.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="${1:-$(cd "$SCRIPT_DIR/.." && pwd)}"
BACKUP_SCRIPT="${REPO_DIR}/ansible/roles/deploy-coolify/files/coolify-backup.sh"

PASS=0; FAIL=0; TOTAL=0
pass() { PASS=$((PASS + 1)); TOTAL=$((TOTAL + 1)); echo "PASS [$TOTAL] $1"; }
fail() { FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); echo "FAIL [$TOTAL] $1"; }

ID=$$
NET="backup-test-${ID}"
cleanup() {
    docker rm -f "bk-db-${ID}" "bk-restore-${ID}" 2>/dev/null || true
    docker network rm "$NET" 2>/dev/null || true
}
trap cleanup EXIT
cleanup

WORK=$(mktemp -d)
BACKUP_DIR="${WORK}/backups"
DATA_DIR="${WORK}/data"
mkdir -p "${BACKUP_DIR}" "${DATA_DIR}/source"
echo "APP_KEY=test-placeholder" > "${DATA_DIR}/source/.env"

docker network create "$NET" >/dev/null 2>&1
docker run -d --rm --name "bk-db-${ID}" --network "$NET" \
    -e POSTGRES_USER=coolify -e POSTGRES_PASSWORD=testpass -e POSTGRES_DB=coolify \
    postgres:15-alpine >/dev/null

for i in $(seq 1 30); do
    docker exec "bk-db-${ID}" pg_isready -U coolify >/dev/null 2>&1 && break
    sleep 1
done

docker exec "bk-db-${ID}" psql -U coolify -d coolify -c "
CREATE TABLE test_golden (id serial PRIMARY KEY, name text NOT NULL);
INSERT INTO test_golden (name) VALUES ('alpha'), ('bravo'), ('charlie');
" >/dev/null

export COOLIFY_BACKUP_DIR="${BACKUP_DIR}"
export COOLIFY_DATA_DIR="${DATA_DIR}"
export COOLIFY_BACKUP_RETENTION_DAYS=7
export COOLIFY_DB_CONTAINER="bk-db-${ID}"

# --- Test 1: Successful backup ---
output=$("${BACKUP_SCRIPT}" 2>&1) && rc=$? || rc=$?
if [ $rc -eq 0 ] && echo "$output" | grep -q "BACKUP OK"; then
    pass "backup succeeds with exit 0"
else
    fail "backup exited $rc: $output"
fi

archive=$(ls "${BACKUP_DIR}"/coolify-*.tar.gz 2>/dev/null | head -1)
if [ -n "$archive" ]; then
    [ "$(stat -c '%a' "$archive")" = "600" ] && pass "archive permissions 0600" || fail "archive permissions wrong"
else
    fail "no archive created"
fi

tar tzf "$archive" 2>/dev/null | grep -q '\.sql' && pass "archive contains dump" || fail "missing dump"
tar tzf "$archive" 2>/dev/null | grep -q '\.env' && pass "archive contains .env" || fail "missing .env"

# --- Test 2: Restore and verify ---
RESTORE="${WORK}/restore"
mkdir -p "$RESTORE"
tar xzf "$archive" -C "$RESTORE"
dump_file=$(find "$RESTORE" -name '*.sql' -type f | head -1)

if [ -z "$dump_file" ]; then
    fail "no dump in archive"
else
    docker run -d --rm --name "bk-restore-${ID}" --network "$NET" \
        -e POSTGRES_USER=coolify -e POSTGRES_PASSWORD=testpass -e POSTGRES_DB=restore_test \
        postgres:15-alpine >/dev/null
    for i in $(seq 1 30); do
        docker exec "bk-restore-${ID}" pg_isready -U coolify >/dev/null 2>&1 && break
        sleep 1
    done
    docker cp "$dump_file" "bk-restore-${ID}:/tmp/restore.sql"
    docker exec "bk-restore-${ID}" pg_restore -U coolify -d restore_test --clean --if-exists /tmp/restore.sql 2>/dev/null || true
    restored=$(docker exec "bk-restore-${ID}" psql -U coolify -d restore_test -t -A -c "SELECT name FROM test_golden ORDER BY id;")
    [ "$restored" = $'alpha\nbravo\ncharlie' ] && pass "restored data matches (3 rows)" || fail "data mismatch: $restored"
    docker rm -f "bk-restore-${ID}" >/dev/null 2>&1 || true
fi

# --- Test 3: Failed dump prevents pruning ---
docker stop "bk-db-${ID}" >/dev/null
touch -d "30 days ago" "${BACKUP_DIR}/coolify-19700101-0000.tar.gz"

fail_output=$("${BACKUP_SCRIPT}" 2>&1) && fail_rc=$? || fail_rc=$?
[ $fail_rc -ne 0 ] && pass "failed dump exits non-zero ($fail_rc)" || fail "failed dump exited 0"
[ -f "${BACKUP_DIR}/coolify-19700101-0000.tar.gz" ] && pass "old backup not pruned after failure" || fail "old backup pruned despite failure"
[ "$(ls "${BACKUP_DIR}"/coolify-*.tar.gz 2>/dev/null | wc -l)" -eq 2 ] && pass "no incomplete archive after failure" || fail "unexpected archive count"

# --- Test 4: Pruning after success ---
docker start "bk-db-${ID}" >/dev/null
for i in $(seq 1 30); do
    docker exec "bk-db-${ID}" pg_isready -U coolify >/dev/null 2>&1 && break
    sleep 1
done
export COOLIFY_BACKUP_RETENTION_DAYS=0
"${BACKUP_SCRIPT}" >/dev/null 2>&1 || true
[ ! -f "${BACKUP_DIR}/coolify-19700101-0000.tar.gz" ] && pass "old backup pruned after success" || fail "old backup not pruned"

echo ""
echo "────────────────────────────"
echo "Backup tests: ${PASS} passed, ${FAIL} failed (of ${TOTAL})"
echo "────────────────────────────"
[ "$FAIL" -eq 0 ]
