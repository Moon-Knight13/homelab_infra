variable "coolify_endpoint" {
  description = "Coolify API base URL (set via TF_VAR_coolify_endpoint or -var-file)"
  type        = string
}

variable "coolify_token" {
  description = "Coolify API token (set via COOLIFY_TOKEN env var)"
  type        = string
  sensitive   = true
}
