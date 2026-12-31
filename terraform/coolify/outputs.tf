output "server_uuid" {
  description = "Localhost server UUID in Coolify"
  value       = local.localhost.uuid
}

output "coolify_version" {
  description = "Running Coolify version"
  value       = data.coolify_version.current
}

output "project_ids" {
  description = "Map of project name to Coolify project UUID"
  value = {
    homelab-core  = coolify_project.homelab_core.uuid
    homelab-media = coolify_project.homelab_media.uuid
    homelab-infra = coolify_project.homelab_infra.uuid
  }
}

output "environment_ids" {
  description = "Map of project name to production environment UUID"
  value = {
    homelab-core  = coolify_project_environment.core_production.uuid
    homelab-media = coolify_project_environment.media_production.uuid
    homelab-infra = coolify_project_environment.infra_production.uuid
  }
}
