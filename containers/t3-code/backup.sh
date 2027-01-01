#!/usr/bin/env bash
# backup.sh — backup T3 Code state volume to a target directory.
# Designed for cron or Coolify scheduled backup.
# Idempotent: overwrites previous backup at same path.
#
# Usage:
#   backup.sh /data/backups/t3-code          # local backup
#   backup.sh user@nas:/backups/t3-code      # rsync to NAS
#
# Retains last N backups (RETENTION, default 7).
set -euo pipefail

CONTAINER_FILTER="name=t3-code"
BACKUP_TARGET="${1:-/data/backups/t3-code}"
RETENTION="${RETENTION:-7}"
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
ARCHIVE="t3-code-backup-${TIMESTAMP}.tar.gz"

_log() { echo "$(date -Iseconds) $*"; }

# Find container
CONTAINER=$(docker ps -q --filter "$CONTAINER_FILTER" | head -1)
if [[ -z "$CONTAINER" ]]; then
    _log "ERROR: no running t3-code container"
    exit 1
fi

# Get volume mount path
T3_DATA=$(docker inspect "$CONTAINER" --format '{{range .Mounts}}{{if eq .Destination "/home/t3code/.t3"}}{{.Source}}{{end}}{{end}}')
if [[ -z "$T3_DATA" ]]; then
    _log "ERROR: cannot find .t3 volume mount"
    exit 1
fi

_log "Backing up $T3_DATA to $BACKUP_TARGET/$ARCHIVE"

if [[ "$BACKUP_TARGET" == *:* ]]; then
    # Remote backup via rsync
    TMPDIR=$(mktemp -d)
    tar -czf "$TMPDIR/$ARCHIVE" -C "$(dirname "$T3_DATA")" "$(basename "$T3_DATA")"
    rsync -az "$TMPDIR/$ARCHIVE" "$BACKUP_TARGET/"
    rm -rf "$TMPDIR"
else
    # Local backup
    mkdir -p "$BACKUP_TARGET"
    tar -czf "$BACKUP_TARGET/$ARCHIVE" -C "$(dirname "$T3_DATA")" "$(basename "$T3_DATA")"

    # Rotate old backups
    ls -t "$BACKUP_TARGET"/t3-code-backup-*.tar.gz 2>/dev/null \
        | tail -n +$((RETENTION + 1)) \
        | xargs -r rm -f
fi

_log "Backup complete: $ARCHIVE ($(du -h "$BACKUP_TARGET/$ARCHIVE" 2>/dev/null | cut -f1 || echo 'remote'))"
