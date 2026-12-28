#!/usr/bin/env bash
# Coolify instance backup: consistent Postgres dump + data directory archive.
# Deployed by Ansible; run by cron as root.
#
# Exit codes: 0 = success (prune runs), 1 = failure (no prune, no corrupt archive).
# A tar exit of 1 (file changed during read) is tolerated; exit >= 2 is a failure.
#
# WARNING: backups share a disk with Coolify. Off-host copies are a separate concern.
set -euo pipefail

BACKUP_DIR="${COOLIFY_BACKUP_DIR:-/data/coolify-backups}"
DATA_DIR="${COOLIFY_DATA_DIR:-/data/coolify}"
RETENTION_DAYS="${COOLIFY_BACKUP_RETENTION_DAYS:-7}"
DB_CONTAINER="${COOLIFY_DB_CONTAINER:-coolify-db}"
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
ARCHIVE="${BACKUP_DIR}/coolify-${TIMESTAMP}.tar.gz"
DUMP_FILE="${BACKUP_DIR}/.coolify-db-${TIMESTAMP}.sql"

cleanup_incomplete() {
    rm -f "${ARCHIVE}" "${DUMP_FILE}"
}

trap cleanup_incomplete EXIT

# --- 1. Postgres dump ---
# pg_dump runs inside the container as the postgres user.
# No password in process arguments: the container's entrypoint sets PGPASSWORD.
if ! docker exec "${DB_CONTAINER}" pg_dump -U coolify -Fc -f /tmp/coolify-backup.sql coolify 2>&1; then
    echo "BACKUP FAILED: pg_dump error" >&2
    exit 1
fi

# Copy dump out of the container to the host backup directory.
if ! docker cp "${DB_CONTAINER}":/tmp/coolify-backup.sql "${DUMP_FILE}" 2>&1; then
    echo "BACKUP FAILED: could not copy dump from container" >&2
    exit 1
fi

docker exec "${DB_CONTAINER}" rm -f /tmp/coolify-backup.sql

# --- 2. Archive data directory + database dump ---
# --exclude before the path operand, so it takes effect.
# tar exit 1 = "some files changed while being read" — tolerated for a live system.
# Strip leading slash for tar relative path: /data/coolify -> data/coolify
DATA_DIR_REL="${DATA_DIR#/}"
tar_exit=0
tar czf "${ARCHIVE}" \
    --exclude="${DATA_DIR_REL}/backups" \
    -C / "${DATA_DIR_REL}" \
    -C "${BACKUP_DIR}" ".coolify-db-${TIMESTAMP}.sql" \
    || tar_exit=$?

if [ "${tar_exit}" -ge 2 ]; then
    echo "BACKUP FAILED: tar exited ${tar_exit}" >&2
    exit 1
fi

# Set restrictive permissions — archive contains .env and database.
chmod 0600 "${ARCHIVE}"

# Remove the standalone dump file (it is inside the archive now).
rm -f "${DUMP_FILE}"

# --- 3. Prune old backups (only after success) ---
find "${BACKUP_DIR}" -maxdepth 1 -name 'coolify-*.tar.gz' -mtime "+${RETENTION_DAYS}" -delete

# Clear the trap — we succeeded.
trap - EXIT
echo "BACKUP OK: ${ARCHIVE}"
