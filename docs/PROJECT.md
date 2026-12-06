# Project — homelab_infra

## What this repo is

Public pattern repository for a reusable, infrastructure-as-code homelab platform.
Roles, playbooks, templates, CI workflows, and documentation — no deployment specifics.

## Home deployment

The active home deployment uses this pattern under `server-only-into-existing-net`
profile (CAP-23) with a UDR7 as capable-gateway. The deployment overlay lives in a
separate private repo (`homelab_planning/deployments/home/`).

**Current deployment plan:**
`homelab_planning/deployments/home/docs/planning-consolidation-2026-12-06.md`

Architecture: Debian 13 + Coolify (no Proxmox), UDR7 firewall (no pfSense),
4-VLAN on 10.5.x.0/24 with phased additions. ~30 Docker containers on legion,
peanut as NAS, witcher as AI compute, norvuna as game server.

## What's built so far

- UniFi API helper: `scripts/unifi-api.sh` (read-only UDR7 access)
- Ansible unifi-network role: `ansible/roles/unifi-network/` (validates live state against desired-state.yml)
- Ansible apply-network playbook: `ansible/playbooks/apply-network.yml`
- CI: GitHub Actions (ci, semgrep, secret-scan)
- GitHub Pages: explainer docs (describe the reusable PATTERN, not this deployment)

## Open issues

Use `gh issue list` for current work. Key issue: none blocking — planning
consolidation (#69) and service allocation (#61) are resolved.
