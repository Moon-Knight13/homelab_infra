# Project — homelab_infra

## What this repo is

Public pattern repository for a reusable, infrastructure-as-code homelab platform.
Roles, playbooks, templates, CI workflows, and documentation — no deployment specifics.

## Reference deployment

The active reference deployment uses `server-only-into-existing-net` profile (CAP-23)
with a capable-gateway firewall. The deployment overlay lives in a separate private
repo. See the planning consolidation doc there for full architecture decisions.

Architecture: Debian 13 + Coolify + Docker, capable-gateway firewall, multi-VLAN
segmentation with phased additions. Multiple hosts with role-based allocation
(server, NAS, AI compute, game streaming).

## What's built so far

- UniFi capable-gateway adapter: `scripts/unifi-api.sh` (read-only API access)
- Ansible roles: `ansible/roles/` (debian-base, docker-host, deploy-coolify, nftables-docker, gatus, node-exporter, unifi-network, audit, ansible-pull-maintenance)
- Ansible playbooks: `ansible/playbooks/site.yml`, `ansible/playbooks/apply-network.yml`
- CI: GitHub Actions (ci, semgrep, secret-scan)
- Secrets: SOPS+age via `sops-homelab.sh` — see `.claude/skills/homelab-secrets/SKILL.md`
- GitHub Pages: explainer docs (describe the reusable PATTERN, not any deployment)

## Two-repo model

This repo (public pattern) and `Moon-Knight13/homelab_planning` (private overlay) <!-- leak-scan:allow -->
are a coupled pair. Before making any claim about what exists or what's been built,
check BOTH repos: `git log --oneline -10` and read implementation directories
(`ansible/roles/`, `manifests/`, `schemas/`). Planning docs go stale within
sessions — verify against live repo state, not prose summaries.

### Ansible inventory overlay

homelab_infra (public) holds roles, playbooks, and `group_vars`.
homelab_planning (private) holds `hosts.yml` with real IPs and `host_vars/` with <!-- leak-scan:allow -->
per-host feature flags.

All `ansible-playbook` calls need BOTH inventory paths so Ansible merges them:

```bash
ansible-playbook \
  -i ansible/inventory \
  -i /path/to/homelab_planning/deployments/home/inventory \ # leak-scan:allow
  ansible/playbooks/site.yml
```

The planning overlay's `host_vars/` directory holds per-host variables that
shouldn't be in the public repo (e.g. `vault_enabled`, deployment-specific
feature flags). These merge with any `host_vars` in homelab_infra's inventory.

`ansible.cfg` sets `inventory = inventory.example/hosts.yml` for CI and
standalone testing. Real deployments override with `-i` flags as shown above.
A wrapper script or Makefile target can reduce the boilerplate — see the
planning repo's deployment docs for the canonical invocation.

## Architectural Constraints

### Container orchestration
All containers on Legion MUST be Coolify-managed. No standalone `docker compose up`.
Coolify handles lifecycle, Traefik routing, and TLS. Terraform creates Coolify service
resources. Ansible handles post-deploy config only.

### Secrets model
Two-phase. SOPS+age is bootstrap (frozen scope, ~6 keys). HashiCorp Vault is target
state (Coolify-managed, runtime secrets). New services get Vault secrets from day one.
Never add new secret categories to SOPS.

#### Dotenv vs Vault boundary
Two separate domains. No overlap.

**Dotenv (harness secrets)** — lives on operator workstation, never deployed to infra:
- Claude API config, RunPod API key
- MCP server external API keys
- Harness-only configuration (`.env`, `.env.local`)

**Vault (infrastructure secrets)** — deployed to Legion/Peanut via AppRole auth:
- Samba/NAS passwords
- Coolify API tokens
- UniFi API credentials
- Service-to-service auth tokens
- Deploy keys, breakglass passwords

**Rules:**
- Never move harness secrets into Vault.
- Never add infrastructure secrets to dotenv files.
- Dotenv files are operator-scoped, not version-controlled, not deployed.
- Vault paths are provisioned by Terraform/Ansible, consumed at runtime.

### NAS integration
Persistent data and backups target Peanut NAS. Services mounting NAS use Samba paths.
Backup scripts write to NAS.

### DNS / Reverse proxy
Coolify's Traefik handles `*.home.lab` wildcard TLS via mkcert. Each service gets
`<service>.home.lab`. AdGuard DNS (when deployed) resolves to Legion.

### Deployment pattern
Terraform creates Coolify service → Ansible runs post-deploy config (init, secrets,
health) → playbook wires into site.yml. Full pattern: `docs/COOLIFY_SERVICE_PATTERN.md`.

### Credential automation
Never create manual wrapper scripts for sops, terraform credentials, or
ansible-vault. Ansible handles SOPS decryption via `community.sops.load_vars`
in playbook pre_tasks. Terraform credentials are injected by Ansible, not
by manual export. See `docs/COOLIFY_SERVICE_PATTERN.md` Decision 8.

### Prohibited
- Standalone Docker Compose on Legion.
- Manual Coolify UI clicks for service config.
- New SOPS secret categories.
- Manual `sops -d` wrapper scripts or bare `export` for Terraform credentials.
- Deploying services without checking dependencies.

## Open issues

Use `gh issue list` for current work.
