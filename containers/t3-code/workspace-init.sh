#!/usr/bin/env bash
# workspace-init.sh — idempotent workspace bootstrap from workspace.yml.
# Clones repos, creates T3 projects, sets up runtimes.
# Runs on every container start; skips what already exists.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="${SCRIPT_DIR}/workspace.yml"
WORKSPACE="$HOME/Documents"
LOG="$HOME/.t3/userdata/logs/workspace-init.log"

mkdir -p "$WORKSPACE" "$(dirname "$LOG")"

_log() { echo "$(date -Iseconds) $*" | tee -a "$LOG"; }

if ! command -v yq >/dev/null 2>&1; then
    _log "SKIP: yq not installed, cannot parse workspace.yml"
    exit 0
fi

if [[ ! -f "$CONFIG" ]]; then
    _log "SKIP: $CONFIG not found"
    exit 0
fi

# Configure git credential helper if GH_TOKEN is set (private repo access)
if [[ -n "${GH_TOKEN:-}" ]]; then
    git config --global credential.helper '!f() { echo "username=x-access-token"; echo "password=${GH_TOKEN}"; }; f'
    _log "Git credential helper configured from GH_TOKEN"
fi

REPO_COUNT=$(yq '.repos | length' "$CONFIG")
_log "workspace-init: $REPO_COUNT repos declared"

for i in $(seq 0 $((REPO_COUNT - 1))); do
    name=$(yq ".repos[$i].name" "$CONFIG")
    url=$(yq ".repos[$i].url // \"\"" "$CONFIG")
    is_project=$(yq ".repos[$i].project // false" "$CONFIG")
    repo_dir="$WORKSPACE/$name"

    # Clone if missing
    if [[ -n "$url" ]] && [[ ! -d "$repo_dir/.git" ]]; then
        _log "  Cloning $name from $url"
        git clone "$url" "$repo_dir" 2>&1 | tail -1 | tee -a "$LOG" || {
            _log "  WARN: clone failed for $name (missing SSH key or token?)"
            continue
        }
    elif [[ -z "$url" ]] && [[ ! -d "$repo_dir" ]]; then
        _log "  Creating directory $name (no-repo project)"
        mkdir -p "$repo_dir"
    else
        _log "  OK: $name exists"
    fi

    # Pull latest on existing repos (non-blocking)
    if [[ -d "$repo_dir/.git" ]]; then
        git -C "$repo_dir" pull --ff-only 2>/dev/null || true
    fi

    # Register as T3 project (idempotent — t3 project create skips existing)
    if [[ "$is_project" == "true" ]] && [[ -d "$repo_dir" ]]; then
        t3 project create "$repo_dir" 2>/dev/null || true
    fi

    # Run setup steps
    setup_count=$(yq ".repos[$i].setup | length // 0" "$CONFIG")
    for s in $(seq 0 $((setup_count - 1))); do
        setup_type=$(yq ".repos[$i].setup[$s].type" "$CONFIG")

        case "$setup_type" in
            npm)
                if [[ -f "$repo_dir/package.json" ]] && [[ ! -d "$repo_dir/node_modules" ]]; then
                    _log "  npm install in $name"
                    (cd "$repo_dir" && npm install --no-fund --no-audit 2>&1 | tail -1) | tee -a "$LOG" || true
                fi
                ;;
            python-venv)
                venv_path=$(yq ".repos[$i].setup[$s].path // \".\"" "$CONFIG")
                reqs=$(yq ".repos[$i].setup[$s].requirements // \"\"" "$CONFIG")
                venv_dir="$repo_dir/$venv_path/.venv"
                if [[ ! -d "$venv_dir" ]]; then
                    _log "  Creating Python venv in $name/$venv_path"
                    python3 -m venv "$venv_dir"
                    if [[ -n "$reqs" ]] && [[ -f "$repo_dir/$venv_path/$reqs" ]]; then
                        "$venv_dir/bin/pip" install -q -r "$repo_dir/$venv_path/$reqs" 2>&1 | tail -1 | tee -a "$LOG" || true
                    fi
                fi
                ;;
            script)
                run_cmd=$(yq ".repos[$i].setup[$s].run" "$CONFIG")
                _log "  Running: $run_cmd in $name"
                (cd "$repo_dir" && eval "$run_cmd" 2>&1 | tail -3) | tee -a "$LOG" || true
                ;;
        esac
    done
done

_log "workspace-init complete"
