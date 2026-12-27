variable "coolify_endpoint" {
  description = "Coolify API base URL"
  type        = string
  default     = "http://10.5.0.10:8000"
}

variable "coolify_token" {
  description = "Coolify API token (set via COOLIFY_TOKEN env var)"
  type        = string
  sensitive   = true
}
