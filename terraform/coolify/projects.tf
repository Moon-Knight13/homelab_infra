resource "coolify_project" "homelab_core" {
  name        = "homelab-core"
  description = "Core infrastructure services - AdGuard, Gatus, Homepage"
}

resource "coolify_project" "homelab_media" {
  name        = "homelab-media"
  description = "Media stack - Jellyfin, Sonarr, Radarr, Prowlarr"
}

resource "coolify_project" "homelab_infra" {
  name        = "homelab-infra"
  description = "Infrastructure services - Wazuh, Vault, backups"
}
