# DEPRECATED: Vault application is now created by Ansible via Coolify API
# (ansible/roles/deploy-vault/tasks/deploy.yml). This file is kept as
# reference for the resource shape; do not terraform-apply it alongside
# the Ansible-driven deployment.
#
# Original pattern: docs/COOLIFY_SERVICE_PATTERN.md

resource "coolify_application" "vault" {
  name             = "vault"
  description      = "HashiCorp Vault — secrets management"
  project_uuid     = coolify_project.homelab_infra.uuid
  environment_uuid = coolify_environment.infra_production.uuid
  server_uuid      = local.localhost.uuid

  build_pack              = "dockercompose"
  git_repository          = var.git_repository
  git_branch              = var.git_branch
  base_directory          = "/containers/vault"
  docker_compose_location = "/containers/vault/docker-compose.yml"

  # Traefik sees 8200; host binding needed for local init/unseal before
  # Traefik route exists and for the auto-unseal systemd unit on the host.
  ports_exposes  = "8200"
  ports_mappings = "8200:8200"

  instant_deploy = false

  limits_memory = "512M"
  limits_cpus   = "1"
}

# --- environment variables ---------------------------------------------------

resource "coolify_environment_variable" "vault_do_not_track" {
  application_uuid = coolify_application.vault.uuid
  key              = "DO_NOT_TRACK"
  value            = "1"
  is_build  = false
  is_preview = false
}

resource "coolify_environment_variable" "vault_version" {
  application_uuid = coolify_application.vault.uuid
  key              = "VAULT_VERSION"
  value            = var.vault_version
  is_build  = false
  is_preview = false
}

resource "coolify_environment_variable" "vault_port" {
  application_uuid = coolify_application.vault.uuid
  key              = "VAULT_PORT"
  value            = "8200"
  is_build  = false
  is_preview = false
}

resource "coolify_environment_variable" "vault_local_config" {
  application_uuid = coolify_application.vault.uuid
  key              = "VAULT_LOCAL_CONFIG"
  value = jsonencode({
    backend       = { file = { path = "/vault/data" } }
    listener      = { tcp = { address = "0.0.0.0:8200", tls_disable = 1 } }
    ui            = true
    disable_mlock = false
    api_addr      = "http://0.0.0.0:8200"
    log_level     = "info"
    telemetry = {
      disable_hostname          = true
      prometheus_retention_time = "12h"
    }
  })
  is_build  = false
  is_preview = false
}

# --- outputs ------------------------------------------------------------------

output "vault_application_uuid" {
  description = "Coolify application UUID for Vault"
  value       = coolify_application.vault.uuid
}
