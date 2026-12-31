#!/usr/bin/env bash
# Coolify instance backup: consistent Postgres dump + data directory archive.
# Deployed by Ansible; run by systemd coolify-backup.service.
#
# Exit codes: 0 = success (prune runs), non-zero = failure (no prune).
# A tar exit of 1 (file changed during read) is tolerated; exit >= 2 is a failure.
#
# WARNING: backups share a disk with Coolify. Off-host copies are a separate concern.
set -euo pipefail
umask 077

BACKUP_DIR="${COOLIFY_BACKUP_DIR:-/data/coolify-backups}"
DATA_DIR="${COOLIFY_DATA_DIR:-/data/coolify}"
RETENTION_DAYS="${COOLIFY_BACKUP_RETENTION_DAYS:-7}"
DB_CONTAINER="${COOLIFY_DB_CONTAINER:-coolify-db}"
TF_STATE_DIR="${COOLIFY_TF_STATE_DIR:-}"
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
ARCHIVE="${BACKUP_DIR}/coolify-${TIMESTAMP}.tar.gz"
DUMP_FILE="${BACKUP_DIR}/.coolify-db-${TIMESTAMP}.sql"
CONTAINER_DUMP_DIR=""

cleanup() {
    rm -f "${ARCHIVE}" "${DUMP_FILE}"
    if [ -n "${CONTAINER_DUMP_DIR}" ]; then
        docker exec "${DB_CONTAINER}" rm -rf "${CONTAINER_DUMP_DIR}" 2>/dev/null || true
    fi
}

trap cleanup EXIT

# --- 1. Postgres dump ---
# docker exec runs as root; pg_dump connects via local socket with trust auth.
# BusyBox mktemp (postgres:*-alpine) rejects a suffix after the template X's,
# so create a temp dir instead and put the dump file inside it.
CONTAINER_DUMP_DIR=$(docker exec "${DB_CONTAINER}" mktemp -d /tmp/coolify-dump-XXXXXX)
CONTAINER_DUMP="${CONTAINER_DUMP_DIR}/dump.sql"

if ! docker exec "${DB_CONTAINER}" pg_dump -U coolify -Fc -f "${CONTAINER_DUMP}" coolify 2>&1; then
    echo "BACKUP FAILED: pg_dump error" >&2
    exit 1
fi

if ! docker cp "${DB_CONTAINER}:${CONTAINER_DUMP}" "${DUMP_FILE}" 2>&1; then
    echo "BACKUP FAILED: could not copy dump from container" >&2
    exit 1
fi

docker exec "${DB_CONTAINER}" rm -rf "${CONTAINER_DUMP_DIR}"
CONTAINER_DUMP_DIR=""

# --- 2. Archive data directory + database dump + optional TF state ---
# --exclude before the path operand, so it takes effect.
# Strip leading slash for tar relative path: /data/coolify -> data/coolify
DATA_DIR_REL="${DATA_DIR#/}"
TF_STATE_ARGS=()
if [ -n "${TF_STATE_DIR}" ] && [ -d "${TF_STATE_DIR}" ]; then
    TF_STATE_DIR_REL="${TF_STATE_DIR#/}"
    TF_STATE_ARGS=(-C / "${TF_STATE_DIR_REL}")
fi
tar_exit=0
tar czf "${ARCHIVE}" \
    --exclude="${DATA_DIR_REL}/backups" \
    -C / "${DATA_DIR_REL}" \
    -C "${BACKUP_DIR}" ".coolify-db-${TIMESTAMP}.sql" \
    "${TF_STATE_ARGS[@]}" \
    || tar_exit=$?

if [ "${tar_exit}" -ge 2 ]; then
    echo "BACKUP FAILED: tar exited ${tar_exit}" >&2
    exit 1
fi

rm -f "${DUMP_FILE}"

# --- 3. Prune old backups (only after success) ---
find "${BACKUP_DIR}" -maxdepth 1 -name 'coolify-*.tar.gz' -mtime "+${RETENTION_DAYS}" -delete

trap - EXIT
echo "BACKUP OK: ${ARCHIVE}"
