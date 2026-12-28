# Secret Generation — Operator Reference

Agent workflow and no_log rules: `.claude/skills/homelab-secrets/SKILL.md`.

## Operator commands (require interactive terminal)

```bash
sops-homelab.sh show coolify       # Coolify secrets only
sops-homelab.sh show breakglass    # Breakglass passwords only
sops-homelab.sh show all           # Everything
sops-homelab.sh decrypt <file>     # Full decrypted output
sops-homelab.sh edit <file>        # Open in $EDITOR
```

These refuse to run without a TTY. The check prevents accidental exposure in CI
or agent context. It is not a security boundary.

## Secret types (generate --type)

| Type | Description | Default length |
|------|-------------|---------------|
| `password` | Alphanumeric + symbols | 32 chars |
| `token` | Hex string (length = byte count) | 32 bytes |
| `key` | Base64 random bytes | 32 bytes |
| `diceware` | Passphrase via generate-diceware.py | 5 words |

## Vault migration (CAP-8 Phase 2)

When a vault replaces SOPS, secrets are regenerated in the new backend.
The `generate <name>` interface does not change. Playbooks load from the
vault's lookup plugin, keyed by the same names.
