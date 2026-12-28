#!/usr/bin/env bash
# Test the coolify-backup.sh script with a throwaway Postgres container.
# Runs locally — never touches legion.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="${1:?Usage: $0 <repo-root>}"
BACKUP_SCRIPT="${REPO_DIR}/ansible/roles/deploy-coolify/files/coolify-backup.sh"

PASS=0
FAIL=0
TOTAL=0

pass() { PASS=$((PASS + 1)); TOTAL=$((TOTAL + 1)); echo "PASS [$TOTAL] $1"; }
fail() { FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); echo "FAIL [$TOTAL] $1"; }

cleanup() {
    docker rm -f test-coolify-db test-coolify test-coolify-restore 2>/dev/null || true
    docker network rm test-coolify-net 2>/dev/null || true
}
trap cleanup EXIT

BACKUP_DIR="$(mktemp -d "${SCRIPT_DIR}/backups-XXXX")"
DATA_DIR="$(mktemp -d "${SCRIPT_DIR}/data-XXXX")"
mkdir -p "${DATA_DIR}/source"

# Create a fake .env to verify it ends up in the archive
echo "APP_KEY=test-placeholder" > "${DATA_DIR}/source/.env"

cleanup

# --- Setup: Postgres 15 container mimicking Coolify ---
docker network create test-coolify-net >/dev/null 2>&1
docker run -d --name test-coolify-db \
    --network test-coolify-net \
    -e POSTGRES_USER=coolify \
    -e POSTGRES_PASSWORD=testpass \
    -e POSTGRES_DB=coolify \
    postgres:15-alpine >/dev/null

# Fake coolify container (just needs to exist for the name reference)
docker run -d --name test-coolify \
    --network test-coolify-net \
    alpine:latest sleep 3600 >/dev/null

# Wait for Postgres to be ready
for i in $(seq 1 30); do
    if docker exec test-coolify-db pg_isready -U coolify >/dev/null 2>&1; then
        break
    fi
    sleep 1
done

# Seed data
docker exec test-coolify-db psql -U coolify -d coolify -c "
CREATE TABLE test_golden (id serial PRIMARY KEY, name text NOT NULL);
INSERT INTO test_golden (name) VALUES ('alpha'), ('bravo'), ('charlie');
" >/dev/null

# --- Test 1: Successful backup produces archive with database dump ---
export COOLIFY_BACKUP_DIR="${BACKUP_DIR}"
export COOLIFY_DATA_DIR="${DATA_DIR}"
export COOLIFY_BACKUP_RETENTION_DAYS=7
export COOLIFY_DB_CONTAINER=test-coolify-db

output=$("${BACKUP_SCRIPT}" 2>&1) && rc=$? || rc=$?
if [ $rc -eq 0 ] && echo "$output" | grep -q "BACKUP OK"; then
    pass "backup succeeds with exit 0"
else
    fail "backup exited $rc: $output"
fi

# Check archive exists and has correct permissions
archive=$(ls "${BACKUP_DIR}"/coolify-*.tar.gz 2>/dev/null | head -1)
if [ -n "$archive" ]; then
    perms=$(stat -c '%a' "$archive")
    if [ "$perms" = "600" ]; then
        pass "archive permissions are 0600"
    else
        fail "archive permissions are $perms, expected 0600"
    fi
else
    fail "no archive file created"
fi

# Check archive contains database dump
if tar tzf "$archive" 2>/dev/null | grep -q '\.sql'; then
    pass "archive contains database dump"
else
    fail "archive missing database dump"
fi

# Check archive contains .env
if tar tzf "$archive" 2>/dev/null | grep -q '\.env'; then
    pass "archive contains .env file"
else
    fail "archive missing .env"
fi

# --- Test 2: Restore and verify data ---
RESTORE_DIR="$(mktemp -d "${SCRIPT_DIR}/restore-XXXX")"
tar xzf "$archive" -C "${RESTORE_DIR}"

# Find the dump file
dump_file=$(find "${RESTORE_DIR}" -name '*.sql' -type f | head -1)
if [ -z "$dump_file" ]; then
    fail "no dump file found in extracted archive"
else
    # Restore into a fresh Postgres
    docker rm -f test-coolify-restore 2>/dev/null || true
    docker run -d --name test-coolify-restore \
        --network test-coolify-net \
        -e POSTGRES_USER=coolify \
        -e POSTGRES_PASSWORD=testpass \
        -e POSTGRES_DB=restore_test \
        postgres:15-alpine >/dev/null

    for i in $(seq 1 30); do
        if docker exec test-coolify-restore pg_isready -U coolify >/dev/null 2>&1; then
            break
        fi
        sleep 1
    done

    # Restore from custom-format dump
    docker cp "$dump_file" test-coolify-restore:/tmp/restore.sql
    docker exec test-coolify-restore pg_restore -U coolify -d restore_test --clean --if-exists /tmp/restore.sql 2>/dev/null || true

    # Compare rows
    restored=$(docker exec test-coolify-restore psql -U coolify -d restore_test -t -A -c "SELECT name FROM test_golden ORDER BY id;")
    expected=$'alpha\nbravo\ncharlie'
    if [ "$restored" = "$expected" ]; then
        pass "restored data matches original (3 rows verified)"
    else
        fail "data mismatch — expected: $expected — got: $restored"
    fi

    docker rm -f test-coolify-restore >/dev/null 2>&1 || true
fi

# --- Test 3: Failed dump prevents pruning ---
# Stop the DB so pg_dump fails
docker stop test-coolify-db >/dev/null

# Create a "good" old backup to verify it isn't pruned
touch -d "30 days ago" "${BACKUP_DIR}/coolify-19700101-0000.tar.gz"

fail_output=$("${BACKUP_SCRIPT}" 2>&1) && fail_rc=$? || fail_rc=$?
if [ $fail_rc -ne 0 ]; then
    pass "failed dump exits non-zero ($fail_rc)"
else
    fail "failed dump exited 0"
fi

# The old file must still exist (no pruning after failure)
if [ -f "${BACKUP_DIR}/coolify-19700101-0000.tar.gz" ]; then
    pass "old backup not pruned after failure"
else
    fail "old backup was pruned despite failure"
fi

# No new archive created from failed run
new_count=$(ls "${BACKUP_DIR}"/coolify-*.tar.gz 2>/dev/null | wc -l)
# Should be 2: the successful one + the old sentinel
if [ "$new_count" -eq 2 ]; then
    pass "no incomplete archive left after failure"
else
    fail "unexpected archive count after failure: $new_count"
fi

# --- Test 4: Pruning works after success ---
docker start test-coolify-db >/dev/null
for i in $(seq 1 30); do
    if docker exec test-coolify-db pg_isready -U coolify >/dev/null 2>&1; then
        break
    fi
    sleep 1
done

export COOLIFY_BACKUP_RETENTION_DAYS=0
"${BACKUP_SCRIPT}" >/dev/null 2>&1 || true

# The old sentinel (30 days) should be pruned now
if [ ! -f "${BACKUP_DIR}/coolify-19700101-0000.tar.gz" ]; then
    pass "old backup pruned after successful run"
else
    fail "old backup NOT pruned (retention=0 days)"
fi

# --- Summary ---
echo ""
echo "────────────────────────────"
echo "Backup tests: ${PASS} passed, ${FAIL} failed (of ${TOTAL})"
echo "────────────────────────────"

[ "$FAIL" -eq 0 ]
