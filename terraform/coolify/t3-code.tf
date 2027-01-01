# T3 Code orchestration server — Coolify Git deploy from containers/t3-code/.
#
# Port 3773 is mapped to the host for T3 peer protocol (device pairing,
# environment linking, thread transfer). HTTP traffic routes through Traefik.
# Exception to Traefik-only default per COOLIFY_SERVICE_PATTERN.md § Port exposure.

variable "t3_code_channel" {
  description = "T3 Code release channel (stable or nightly)"
  type        = string
  default     = "nightly"
}

resource "coolify_application" "t3_code" {
  name        = "t3-code"
  description = "T3 Code orchestration server — containerized deployment"

  project_uuid     = coolify_project.homelab_infra.uuid
  environment_uuid = coolify_project_environment.infra_production.uuid
  server_uuid      = local.localhost.uuid

  build_pack              = "dockercompose"
  git_repository          = "https://github.com/Moon-Knight13/homelab_infra"
  git_branch              = "main"
  base_directory          = "/containers/t3-code"
  docker_compose_location = "/docker-compose.yml"

  ports_exposes  = "3773"
  ports_mappings = "3773:3773"

  limits_memory = "8192"
  limits_cpus   = "4"

  instant_deploy = false
}

resource "coolify_environment_variable" "t3_code_do_not_track" {
  application_uuid = coolify_application.t3_code.uuid
  key              = "DO_NOT_TRACK"
  value            = "1"
  is_build_time    = false
}

resource "coolify_environment_variable" "t3_code_host" {
  application_uuid = coolify_application.t3_code.uuid
  key              = "T3CODE_HOST"
  value            = "0.0.0.0"
  is_build_time    = false
}

resource "coolify_environment_variable" "t3_code_port" {
  application_uuid = coolify_application.t3_code.uuid
  key              = "T3CODE_PORT"
  value            = "3773"
  is_build_time    = false
}

resource "coolify_environment_variable" "t3_code_channel" {
  application_uuid = coolify_application.t3_code.uuid
  key              = "T3_CHANNEL"
  value            = var.t3_code_channel
  is_build_time    = true
}

resource "coolify_environment_variable" "t3_code_memory_limit" {
  application_uuid = coolify_application.t3_code.uuid
  key              = "T3_MEMORY_LIMIT"
  value            = "8G"
  is_build_time    = false
}

resource "coolify_environment_variable" "t3_code_cpu_limit" {
  application_uuid = coolify_application.t3_code.uuid
  key              = "T3_CPU_LIMIT"
  value            = "4.0"
  is_build_time    = false
}

output "t3_code_application_uuid" {
  description = "T3 Code Coolify application UUID"
  value       = coolify_application.t3_code.uuid
}
