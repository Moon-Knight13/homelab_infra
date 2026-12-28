# Secret Generation Workflow

Automate secret creation for deployments without exposing values to LLM context.

## Overview

`sops-homelab.sh generate` creates cryptographically strong secrets and writes
them encrypted into SOPS files. The value never appears in stdout, stderr,
process arguments, shell traces, or logs. Agents use secret names only;
the operator uses `show`, `decrypt`, and `edit` for value access.

This is an interim measure using SOPS+age. When a vault (e.g. Infisical,
CAP-8 Phase 2) replaces SOPS, the `generate` interface stays the same —
only the storage backend changes. Playbooks and agent workflows need no update
because they reference secret names, not storage paths.

## Agent workflow

Agents generate secrets by name. They never see values.

```bash
# Generate a password (default: 32-char alphanumeric+symbols)
./scripts/sops-homelab.sh generate coolify_admin_password

# Generate a hex token
./scripts/sops-homelab.sh generate api_token --type token --length 16

# Generate a diceware passphrase
./scripts/sops-homelab.sh generate console_pass --type diceware

# Rotate an existing secret
./scripts/sops-homelab.sh generate coolify_admin_password --rotate

# Target a specific SOPS file
./scripts/sops-homelab.sh generate db_password \
  --file ansible/inventory/host_vars/nas.sops.yml
```

Output is name and status only: `generated: coolify_admin_password in server.sops.yml`

## Operator workflow

Commands that reveal decrypted values require an interactive terminal:

```bash
# View secrets by category
./scripts/sops-homelab.sh show coolify
./scripts/sops-homelab.sh show breakglass
./scripts/sops-homelab.sh show all

# Decrypt entire file (pipe to less, etc.)
./scripts/sops-homelab.sh decrypt ansible/inventory/group_vars/server.sops.yml

# Edit in $EDITOR
./scripts/sops-homelab.sh edit ansible/inventory/group_vars/server.sops.yml
```

These refuse to run without a TTY (stdin and stdout). This prevents accidental
exposure through CI, agent threads, or piped commands. The check is a safety net,
not a security boundary: an operator who can run this script can also call
`sops -d` directly.

## Secret types

| Type | Description | Default length |
|------|-------------|---------------|
| `password` | Alphanumeric + symbols (`!@#$%^&*()-_=+`) | 32 chars |
| `token` | Hex string (length = byte count, output = 2× hex) | 32 bytes |
| `key` | Base64-encoded random bytes | 32 bytes |
| `diceware` | Passphrase via generate-diceware.py (length ignored) | 5 words |

## Value opacity guarantees

The secret value never enters:
- A shell variable (Python writes directly to temp file)
- A process argument visible in `/proc/*/cmdline`
- stdout or stderr
- Shell trace output (`set -x` / `bash -x`)
- The audit log (logs operation and name, not value)

Encryption happens via `sops -e --age <pubkey>` on a temp file that Python built.
The temp directory is cleaned up on exit, including on error.

## Vault migration note

When the vault arrives (CAP-8 Phase 2), secrets are regenerated — not copied —
in the new backend. `generate` will write to the vault instead of SOPS. The
interface (`generate <name> [--type ...] [--rotate]`) does not change. Playbooks
load secrets from the vault's render-to-file or lookup plugin, keyed by the
same names.

## Ansible no_log coverage

All tasks that handle decrypted values have `no_log: true`:
- `community.sops.load_vars` calls in playbooks
- Template tasks that interpolate secrets
- Shell tasks that consume secrets
- Bootstrap/configure tasks in deploy-coolify role

### Does -vvv or ANSIBLE_DEBUG leak no_log values?

**No.** When `no_log: true` is set on a task, Ansible replaces the entire task
result with `"censored"` before any output — including `-vvv` verbose mode and
`ANSIBLE_DEBUG=1`. The no_log filter runs before the callback plugin sees the
result.

Source: [Ansible docs — Keeping secrets](https://docs.ansible.com/ansible/latest/reference_appendices/faq.html#how-do-i-keep-secret-data-in-my-playbook)
and confirmed by test (`tests/test-ansible-nolog.sh`).

**Caveat:** `ANSIBLE_DISPLAY_ARGS_TO_STDOUT=True` (off by default) would show
task arguments, which could include templated secret values. Keep the default.
