# Project — homelab_infra

## What this repo is

Public pattern repository for a reusable, infrastructure-as-code homelab platform.
Roles, playbooks, templates, CI workflows, and documentation — no deployment specifics.

## Reference deployment

The active reference deployment uses `server-only-into-existing-net` profile (CAP-23)
with a capable-gateway firewall. The deployment overlay lives in a separate private
repo. See the planning consolidation doc there for full architecture decisions.

Architecture: Debian 13 + Coolify + Docker, capable-gateway firewall, multi-VLAN
segmentation with phased additions. Multiple hosts with role-based allocation
(server, NAS, AI compute, game streaming).

## What's built so far

- UniFi capable-gateway adapter: `scripts/unifi-api.sh` (read-only API access)
- Ansible roles: `ansible/roles/` (unifi-network, debian-base, docker-host, coolify)
- Ansible playbooks: `ansible/playbooks/apply-network.yml`
- CI: GitHub Actions (ci, semgrep, secret-scan)
- GitHub Pages: explainer docs (describe the reusable PATTERN, not any deployment)

## Open issues

Use `gh issue list` for current work.
