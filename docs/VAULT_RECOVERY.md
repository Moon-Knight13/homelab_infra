# Vault Recovery Procedure

Recovery procedure for HashiCorp Vault on the homelab. Vault runs on Legion
via Coolify with file storage backend, auto-unseal from local key file.

## Backup Locations

| Location | Path | Purpose |
|----------|------|---------|
| **Local** (Legion) | `/data/vault-backups/` | Primary backup, same host |
| **NAS** (Peanut) | `/mnt/nas/backup/vault/` on Legion → `//peanut/backups` SMB | Off-host backup |
| **Bitwarden** | Operator's vault | Unseal key + root token (human-accessible recovery) |

Backups are `tar.gz` archives of the Vault data directory, taken daily at 03:00
by the `vault-backup.timer` systemd unit. Both local and NAS copies are kept
with count-based retention (default: last 7 snapshots).

## Recovery Model

Vault dies → two paths:

1. **Restore from backup** — re-deploy Vault via IaC, restore data from NAS snapshot
2. **Re-roll credentials** — re-init Vault, re-provision all secrets from scratch

Path 1 is faster when backup is recent. Path 2 is the fallback if backups are
stale or corrupted.

## Restore from Backup

### Prerequisites

- Ansible control host (Frame) with access to homelab_infra repo
- Private overlay inventory configured
- SOPS age key available at `~/.config/sops/age/keys.txt`
- SSH access to Legion

### Steps

#### 1. Re-deploy Vault via Ansible

```bash
ansible-playbook -i <inventory> ansible/playbooks/vault.yml --tags deploy
```

This creates the Coolify application and Docker volume. Vault starts uninitialized.

#### 2. Stop Vault before restore

```bash
ssh legion 'docker stop $(docker ps -q --filter name=vault)'
```

#### 3. Identify backup to restore

From NAS (preferred — off-host copy):
```bash
ssh legion 'ls -lt /mnt/nas/backup/vault/vault-*.tar.gz | head -5'
```

From local (if NAS unavailable):
```bash
ssh legion 'ls -lt /data/vault-backups/vault-*.tar.gz | head -5'
```

#### 4. Restore data to Docker volume

```bash
ssh legion bash -s <<'RESTORE'
  BACKUP="/mnt/nas/backup/vault/vault-YYYYMMDD-HHMMSS.tar.gz"
  VOLUME=$(docker volume inspect vault-data --format '{{ .Mountpoint }}')
  rm -rf "${VOLUME:?}"/*
  tar xzf "$BACKUP" -C "$VOLUME"
  chown -R 100:1000 "$VOLUME"
RESTORE
```

Replace the `BACKUP` path with the actual file chosen in step 3.

#### 5. Start Vault and unseal

```bash
ssh legion 'docker start $(docker ps -aq --filter name=vault)'
```

Auto-unseal triggers via `vault-auto-unseal.service` if the unseal key file
(`/root/.vault-unseal-keys`) is intact. If not, retrieve the unseal key from
Bitwarden and unseal manually:

```bash
ssh legion 'curl -sf -X PUT http://127.0.0.1:8200/v1/sys/unseal \
  -H "Content-Type: application/json" \
  -d "{\"key\": \"<UNSEAL_KEY>\"}"'
```

#### 6. Verify

```bash
ssh legion 'curl -sf http://127.0.0.1:8200/v1/sys/health | python3 -m json.tool'
```

Expected: `"initialized": true`, `"sealed": false`.

#### 7. Re-run full Ansible converge

```bash
ansible-playbook -i <inventory> ansible/playbooks/vault.yml
```

This re-applies policies, periodic token auth, and backup schedule.

## Re-roll Credentials (Full Re-init)

When backup restoration is not viable.

### Steps

1. Deploy Vault via Ansible (creates fresh instance):
   ```bash
   ansible-playbook -i <inventory> ansible/playbooks/vault.yml
   ```

2. Vault initializes automatically. New unseal key and root token are stored to
   `/root/.vault-unseal-keys` and `/root/.vault-root-token` on Legion.

3. **Store new credentials in Bitwarden** — copy unseal key and root token to
   operator's Bitwarden vault.

4. Re-provision all service secrets that were stored in Vault. For each service:
   - Generate new credential
   - Write to Vault KV at the expected path
   - Update the service configuration to use the new credential

5. Verify Ansible periodic token is valid (stored at `/etc/vault/ansible-token`
   on Legion, 1-year self-renewing):
   ```bash
   ssh legion 'vault token lookup -address=http://127.0.0.1:8200 $(cat /etc/vault/ansible-token)'
   ```
   If expired, generate a new periodic token and deploy via Ansible.

## Verifying Backups

Run a manual backup to confirm the pipeline works:

```bash
ssh legion 'sudo /usr/local/sbin/vault-backup.sh'
```

Check both destinations:
```bash
ssh legion 'ls -lh /data/vault-backups/vault-*.tar.gz | tail -1'
ssh legion 'ls -lh /mnt/nas/backup/vault/vault-*.tar.gz | tail -1'
```

Check systemd timer status:
```bash
ssh legion 'systemctl status vault-backup.timer'
ssh legion 'journalctl -u vault-backup.service --since "24 hours ago"'
```

## Troubleshooting

### NAS mount failure

If NAS is unreachable, local backups continue. Check:
```bash
ssh legion 'mountpoint /mnt/nas/backup && echo mounted || echo not-mounted'
ssh legion 'journalctl -u vault-backup.service --since "24 hours ago" | grep NAS'
```

Re-mount manually:
```bash
ssh legion 'mount /mnt/nas/backup'
```

### Backup script failure

Check logs:
```bash
ssh legion 'journalctl -t vault-backup --since "24 hours ago"'
```

### Docker volume missing

If `vault-data` Docker volume does not exist, Vault needs a fresh deploy:
```bash
ansible-playbook -i <inventory> ansible/playbooks/vault.yml --tags deploy
```
