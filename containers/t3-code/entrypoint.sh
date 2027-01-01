#!/usr/bin/env bash
set -euo pipefail

# Fix volume ownership — Docker named volumes mount as root.
# Runs as root (Dockerfile USER root), then drops to t3code via gosu.
T3_HOME="/home/t3code"
if [ "$(id -u)" = "0" ]; then
    chown -R t3code:t3code "$T3_HOME/.t3" 2>/dev/null || true
    chown -R t3code:t3code "$T3_HOME/Documents" 2>/dev/null || true
    exec gosu t3code "$0" "$@"
fi

export HOME="$T3_HOME"

# Ensure persistent directories exist on mounted volumes.
mkdir -p "$HOME/.t3/userdata/logs"
mkdir -p "$HOME/Documents"

# Link optional secret mounts to their expected paths.
# Compose mounts to *-mount paths; we symlink only if they contain files.
_link_mount() {
    local mount="$1" target="$2"
    if [ -d "$mount" ] && [ "$(ls -A "$mount" 2>/dev/null)" ]; then
        mkdir -p "$(dirname "$target")"
        ln -sfn "$mount" "$target"
        echo "  Linked $mount -> $target"
    fi
}

echo "Configuring secret mounts..."
_link_mount "$HOME/.ssh-mount"  "$HOME/.ssh"
_link_mount "$HOME/.age-mount"  "$HOME/.config/sops/age"
_link_mount "$HOME/.gh-mount"   "$HOME/.config/gh"

# SSH known_hosts must be writable (git/ssh append to it).
if [ -L "$HOME/.ssh" ] && [ -d "$HOME/.ssh" ]; then
    # Read-only mount — create writable known_hosts alongside
    if [ ! -w "$HOME/.ssh/known_hosts" ] 2>/dev/null; then
        mkdir -p "$HOME/.ssh-writable"
        cp "$HOME/.ssh/"* "$HOME/.ssh-writable/" 2>/dev/null || true
        rm -f "$HOME/.ssh"
        mv "$HOME/.ssh-writable" "$HOME/.ssh"
        chmod 700 "$HOME/.ssh"
        chmod 600 "$HOME/.ssh/"* 2>/dev/null || true
        echo "  Copied SSH keys to writable directory"
    fi
fi

# Seed default settings on first run (volume empty).
# Existing settings.json on volume is never overwritten.
if [ ! -f "$HOME/.t3/userdata/settings.json" ]; then
    cp "$HOME/settings-seed.json" "$HOME/.t3/userdata/settings.json"
    echo "  Seeded default settings.json"
fi

# Bootstrap workspace (clone repos, register projects, setup runtimes).
# Idempotent — skips what exists. Runs in background so t3 serve starts fast.
if [ -f "$HOME/workspace-init.sh" ]; then
    chmod +x "$HOME/workspace-init.sh"
    "$HOME/workspace-init.sh" &
    INIT_PID=$!
    echo "  workspace-init running in background (PID $INIT_PID)"
fi

# Log startup
echo "$(date -Iseconds) t3-code container starting" \
    >> "$HOME/.t3/userdata/logs/boot-service.log"

echo "T3 Code server starting on ${T3CODE_HOST:-0.0.0.0}:${T3CODE_PORT:-3773}"

# Exec t3 serve — tini handles signals.
exec t3 serve \
    --host "${T3CODE_HOST:-0.0.0.0}" \
    --port "${T3CODE_PORT:-3773}" \
    --lan
