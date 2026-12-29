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
- Ansible roles: `ansible/roles/` (debian-base, docker-host, deploy-coolify, nftables-docker, gatus, node-exporter, unifi-network, audit, ansible-pull-maintenance)
- Ansible playbooks: `ansible/playbooks/site.yml`, `ansible/playbooks/apply-network.yml`
- CI: GitHub Actions (ci, semgrep, secret-scan)
- Secrets: SOPS+age via `sops-homelab.sh` — see `.claude/skills/homelab-secrets/SKILL.md`
- GitHub Pages: explainer docs (describe the reusable PATTERN, not any deployment)

## Two-repo model

This repo (public pattern) and `Moon-Knight13/homelab_planning` (private overlay) <!-- leak-scan:allow -->
are a coupled pair. Before making any claim about what exists or what's been built,
check BOTH repos: `git log --oneline -10` and read implementation directories
(`ansible/roles/`, `manifests/`, `schemas/`). Planning docs go stale within
sessions — verify against live repo state, not prose summaries.

## Open issues

Use `gh issue list` for current work.
