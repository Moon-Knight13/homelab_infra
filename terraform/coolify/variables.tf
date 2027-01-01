variable "coolify_endpoint" {
  description = "Coolify API base URL (set via TF_VAR_coolify_endpoint or -var-file)"
  type        = string
}

variable "coolify_token" {
  description = "Coolify API token (set via COOLIFY_TOKEN env var)"
  type        = string
  sensitive   = true
}

variable "git_repository" {
  description = "Git repository URL for Coolify Git-deployed applications"
  type        = string
  default     = "https://github.com/Moon-Knight13/homelab_infra"
}

variable "git_branch" {
  description = "Git branch for Coolify Git-deployed applications"
  type        = string
  default     = "main"
}

variable "vault_version" {
  description = "HashiCorp Vault image tag"
  type        = string
  default     = "1.18"
}
