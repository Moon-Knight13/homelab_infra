# Security Controls Verification

Maps each security control to its implementation, verification method, and audit frequency.

## Host Hardening

| Control | Implementation | Verification | Frequency |
|---------|---------------|-------------|-----------|
| SSH ciphers restricted to post-quantum + modern | `debian-base` role, `sshd_config.j2` | Drift audit: `sshd -T` output vs expected baseline | Daily (systemd timer) |
| SSH auth limited to pubkey only | `debian-base` role, `sshd_config.j2` | Drift audit: `sshd -T` checks `passwordauthentication`, `pubkeyauthentication` | Daily |
| SSH MaxAuthTries / LoginGraceTime | `debian-base` role, `sshd_config.j2` | Drift audit: `sshd -T` checks `maxauthtries`, `logingracetime` | Daily |
| SSH forwarding disabled | `debian-base` role, `sshd_config.j2` | Drift audit: `sshd -T` checks all forwarding directives | Daily |
| Firewall active with default deny | `debian-base` role, UFW tasks | Drift audit: `ufw status verbose` | Daily |
| Login accounts match Ansible-managed set | `debian-base` role, user tasks | Drift audit: `/etc/passwd` UID >= 1000 comparison | Daily |
| Disk usage below thresholds | Drift audit built-in | Drift audit: `df` output vs 80%/90% thresholds | Daily |
| Unattended security upgrades | `debian-base` role, `50unattended-upgrades.j2` | Manual: `apt-config dump \| grep Unattended` | On deploy |

## Container Hardening

| Control | Implementation | Verification | Frequency |
|---------|---------------|-------------|-----------|
| Read-only root filesystem | Service manifest `hardening.read_only_rootfs` | Drift audit: `docker inspect` ReadonlyRootfs field | Daily |
| Capabilities dropped (cap_drop ALL) | Service manifest `hardening.cap_drop` | Drift audit: `docker inspect` CapDrop field | Daily |
| No privileged containers | Service manifest `hardening.privileged: false` | Drift audit: `docker inspect` Privileged field | Daily |
| Non-root container user | Docker Compose `user` directive | Drift audit: `docker inspect` Config.User field | Daily |
| No Docker socket mount (unless required) | Service-specific compose template | Drift audit: mount point inspection | Daily |
| Memory limits set | Docker Compose `deploy.resources.limits` | Manual: `docker stats --no-stream` | On deploy |
| no-new-privileges | Docker Compose `security_opt` | Manual: `docker inspect` SecurityOpt field | On deploy |

## Network Security

| Control | Implementation | Verification | Frequency |
|---------|---------------|-------------|-----------|
| Docker port bypass blocked | `nftables-docker` role | Manual: `nft list table inet docker_filter` | On deploy |
| Only manifest ports reachable | `nftables-docker` role, allowed_ports list | Manual: port scan from trusted network | On deploy |
| Drop logging enabled | `nftables-docker` role, log_drops setting | Manual: `journalctl -k \| grep nft-docker-drop` | On demand |
| UDR7 firewall rules match policy | `unifi-network` role, `--check` mode | `ansible-playbook apply-network.yml --check` | On change |

## Monitoring and Alerting

| Control | Implementation | Verification | Frequency |
|---------|---------------|-------------|-----------|
| Service health monitored | `gatus` role, endpoint checks | Gatus dashboard: all endpoints green | Continuous (60s) |
| Certificate expiry tracked | Gatus `CERTIFICATE_EXPIRATION` condition | Gatus dashboard: cert checks passing | Continuous |
| Telegram alerts on failure | Gatus alerting config | Manual: trigger test failure, verify alert | On deploy |
| Drift detection scheduled | `audit` role, systemd timer | `systemctl status host-audit.timer` | Daily at 04:00 |

## Supply Chain and Secrets

| Control | Implementation | Verification | Frequency |
|---------|---------------|-------------|-----------|
| No secrets in public repo | `.gitleaks.toml` + CI gitleaks scan | CI: gitleaks check on every PR | Every commit |
| No private hostnames/IPs in public repo | `homelab-leak-guard.sh` hook + AD-13 policy | Pre-commit hook + PR review | Every commit |
| Container images pinned | Service manifest `runtime.image` | Manual: verify no `:latest` without digest | On deploy |
| Ansible vault for sensitive vars | Deployment overlay pattern | Manual: `grep -r password ansible/` finds no plaintext | On change |

## Manual Verification Commands

```bash
# SSH hardening
sshd -T | grep -E 'ciphers|kexalgorithms|macs|permitrootlogin|passwordauthentication'

# Firewall
ufw status verbose

# Container hardening (per container)
docker inspect --format '{{.HostConfig.Privileged}} {{.HostConfig.ReadonlyRootfs}} {{.Config.User}} {{json .HostConfig.CapDrop}}' <container>

# nftables rules
nft list table inet docker_filter

# Drift audit (manual run)
python3 /var/log/drift-audit/audit.py

# Gatus health
curl -s http://localhost:8080/api/v1/endpoints/statuses | jq '.[] | {name, group, results: [.results[0].success]}'
```
