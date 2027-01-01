resource "coolify_environment" "core_production" {
  project_uuid = coolify_project.homelab_core.uuid
  name         = "production"
  description  = "Production environment for core infrastructure services"
}

resource "coolify_environment" "media_production" {
  project_uuid = coolify_project.homelab_media.uuid
  name         = "production"
  description  = "Production environment for media stack services"
}

resource "coolify_environment" "infra_production" {
  project_uuid = coolify_project.homelab_infra.uuid
  name         = "production"
  description  = "Production environment for infrastructure services"
}
