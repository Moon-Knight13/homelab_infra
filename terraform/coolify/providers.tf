terraform {
  required_version = ">= 1.6.0"

  required_providers {
    coolify = {
      source  = "coolify-terraform/coolify"
      version = "~> 0.1.42"
    }
  }
}

provider "coolify" {
  endpoint = var.coolify_endpoint
  token    = var.coolify_token
}
