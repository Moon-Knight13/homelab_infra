# Coolify Terraform Configuration

Manages Coolify project structure and server configuration as IaC.
Provider: [`coolify-terraform/coolify`](https://registry.terraform.io/providers/coolify-terraform/coolify) v0.1.42+.

## Prerequisites

- Terraform >= 1.6.0
- Coolify v4.1+ running (tested with v4.7.13)
- Coolify API enabled: Settings > API (disabled by default)
- API token: Security > API Tokens > create a new token

## Setup

Credentials are managed by Ansible, not manual export. The Coolify playbook
decrypts SOPS secrets at runtime and passes them to Terraform as environment
variables. See `docs/COOLIFY_SERVICE_PATTERN.md` Decision 8.

For one-off plan/apply during development:

```bash
cd terraform/coolify
terraform init
terraform plan   # uses TF_VAR_coolify_token from Ansible environment
terraform apply
```

`coolify_endpoint` has no default. Set it via `TF_VAR_coolify_endpoint`,
`-var-file` (private overlay provides `coolify.tfvars`), or `-var`.

## What's managed

| Resource | File | Purpose |
|----------|------|---------|
| `locals.localhost` (from `data.coolify_servers.all`) | `server.tf` | Read existing localhost server config |
| `data.coolify_version.current` | `server.tf` | Current Coolify version |
| `coolify_project.homelab_core` | `projects.tf` | AdGuard, Gatus, Homepage |
| `coolify_project.homelab_media` | `projects.tf` | Jellyfin, Sonarr, Radarr (empty) |
| `coolify_project.homelab_infra` | `projects.tf` | Wazuh, Vault, backups (empty) |

## Services

Service application resources live flat in this directory, one `.tf` file per
service. Terraform auto-loads all `.tf` files in a directory, so no module block
is needed. Subdirectories are not used — Terraform does not recurse into them.

| Service | File | Build pack |
|---------|------|------------|
| Vault | `vault.tf` | `dockercompose` (Git deploy) |

Pattern: `docs/COOLIFY_SERVICE_PATTERN.md`.

## What's NOT managed (yet)

- Notification channels
- Backup schedules

These will be added incrementally as services are deployed.

## State

Terraform state is local by default (`.terraform/` and `terraform.tfstate`).
Both are gitignored. For shared state, configure a backend in `providers.tf`.
