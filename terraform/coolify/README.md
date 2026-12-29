# Coolify Terraform Configuration

Manages Coolify project structure and server configuration as IaC.
Provider: [`coolify-terraform/coolify`](https://registry.terraform.io/providers/coolify-terraform/coolify) v0.1.42+.

## Prerequisites

- Terraform >= 1.6.0
- Coolify v4.1+ running (tested with v4.7.13)
- Coolify API enabled: Settings > API (disabled by default)
- API token: Security > API Tokens > create a new token

## Setup

```bash
cd terraform/coolify

# Set the API token (never hardcode)
export COOLIFY_TOKEN="your-api-token-here"

terraform init
terraform plan
terraform apply
```

The provider also reads `COOLIFY_ENDPOINT` from the environment if
`coolify_endpoint` is not set. Default points to `http://10.5.0.10:8000`. <!-- leak-scan:allow — private homelab MGMT VLAN -->

## What's managed

| Resource | File | Purpose |
|----------|------|---------|
| `locals.localhost` (from `data.coolify_servers.all`) | `server.tf` | Read existing localhost server config |
| `data.coolify_version.current` | `server.tf` | Current Coolify version |
| `coolify_project.homelab_core` | `projects.tf` | AdGuard, Gatus, Homepage |
| `coolify_project.homelab_media` | `projects.tf` | Jellyfin, Sonarr, Radarr (empty) |
| `coolify_project.homelab_infra` | `projects.tf` | Wazuh, Vault, backups (empty) |

## What's NOT managed (yet)

- Individual service deployments (docker-compose definitions)
- Environment variables per service
- Proxy/domain configuration
- Notification channels
- Backup schedules

These will be added incrementally as services are deployed via manifests.

## Adding a service

Once a service manifest exists in `manifests/`, create a corresponding
`coolify_service` resource here. The provider supports docker-compose
services via `coolify_service` with `type = "docker-compose"`.

## State

Terraform state is local by default (`.terraform/` and `terraform.tfstate`).
Both are gitignored. For shared state, configure a backend in `providers.tf`.
