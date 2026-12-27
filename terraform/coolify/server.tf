data "coolify_servers" "all" {}

data "coolify_version" "current" {}

locals {
  localhost = one([
    for s in data.coolify_servers.all.servers : s
    if s.ip == "localhost" || s.ip == "127.0.0.1" || s.ip == "host.docker.internal"
  ])
}
