# Coolify Service Deployment Pattern

Canonical pattern for deploying services through Coolify on Legion. Every
Coolify-managed service follows this document. Deviations require a documented
exception in the service's own role defaults.

## Design Decisions

### 1. Terraform creates, Ansible configures

**Decision:** Terraform creates the Coolify application resource and sets its
environment variables. Ansible handles post-deploy configuration only (init,
secrets provisioning, health checks, backup).

**Why:** Terraform already manages Coolify projects, environments, and server
lookups (`terraform/coolify/`). The `coolify-terraform/coolify` provider
(v0.1.42+) supports `coolify_application` with `build_pack = "dockercompose"`,
port mappings, resource limits, and `coolify_environment_variable` for env vars.
Moving service creation into Terraform keeps all Coolify resource definitions in
one place with state tracking, plan/apply review, and drift detection. PR #176's
Ansible-API approach duplicates what Terraform already does without state
tracking.

**Boundary:**

| Concern | Owner | Tool |
|---------|-------|------|
| Coolify project/environment structure | Terraform | `coolify_project`, `coolify_project_environment` |
| Application creation + config | Terraform | `coolify_application` |
| Environment variables | Terraform | `coolify_environment_variable` or `coolify_envs_bulk` |
| Port mappings, resource limits | Terraform | `coolify_application` attributes |
| Traefik route files | Ansible | Template to `proxy/dynamic/` |
| Service init (unseal, bootstrap) | Ansible | Role post-deploy tasks |
| Secrets provisioning | Ansible | Vault AppRole tasks |
| Health checks, verification | Ansible | Role verify tasks |
| Backup scripts + timers | Ansible | Role backup tasks |

### 2. Container naming

**Decision:**

- **Docker hostname:** The service name (`t3-code`, `vault`, `gatus`), never
  the host machine name. Each container identifies itself by what it runs, not
  where it runs.
- **Container name:** Let Coolify manage. Do not set `container_name` in compose
  files deployed through Coolify — Coolify appends its own suffix for lifecycle
  management.
- **Image tags:** Coolify manages build tags for Git-deployed apps. For
  pre-built images, pin the version in Terraform (`hashicorp/vault:1.18`).

**Why:** Setting hostname to the machine name (`legion`) makes containers
indistinguishable from each other and from the host. Service-specific display
names (like T3 environment labels) belong in the service's own configuration,
not Docker hostname.

### 3. Port exposure

**Decision:** Default is Traefik-only routing. No host port binding unless the
service protocol requires it.

| Mode | When | Example |
|------|------|---------|
| Traefik only | HTTP/HTTPS services with `*.home.lab` domain | Gatus, Homepage, Coolify UI |
| Host port + Traefik | Service needs both web UI and a non-HTTP protocol | T3 Code (web UI via Traefik, peer protocol on 3773) |
| Host port only | No web UI, raw TCP/UDP protocol | DNS (53), MQTT |

**Terraform fields:**

- `ports_exposes`: container ports Traefik routes to (e.g., `"3000"`)
- `ports_mappings`: host:container bindings for direct access (e.g., `"3773:3773"`)

Only add `ports_mappings` when a client outside Traefik must reach the container
directly. Document the reason in the Terraform resource comment.

### 4. Traefik routing

**Decision:** File-based dynamic configuration. Ansible templates route files to
Coolify's Traefik dynamic config directory
(`/data/coolify/proxy/dynamic/<service>-router.yml`).

**Why not Coolify native labels:**

- mkcert TLS is already file-based (`traefik-tls.yml.j2`, `tls-certificates.yml`)
- File-based config supports WebSocket upgrades, custom middleware, and
  multi-entrypoint routing without rebuilding the container
- Route files are independently deployable — update routing without redeploying
  the application
- Consistent pattern: Coolify UI, Vault, and T3 Code all use the same mechanism

**Route file template standard:**

```yaml
# <service>-router.yml.j2
http:
  routers:
    <service>-https:
      entryPoints:
        - https
      rule: "Host(`<service>.{{ coolify_tls_domain }}`)"
      service: <service>
      tls: {}

    <service>-http:
      entryPoints:
        - http
      rule: "Host(`<service>.{{ coolify_tls_domain }}`)"
      middlewares:
        - <service>-redirect-https
      service: <service>

  middlewares:
    <service>-redirect-https:
      redirectScheme:
        scheme: https

  services:
    <service>:
      loadBalancer:
        servers:
          - url: "http://<docker-hostname>:<container-port>"
```

Add WebSocket routers only when the service requires them (T3 Code, Coolify UI).

### 5. Telemetry and security

**Decision:** All Coolify-managed services get `DO_NOT_TRACK=1` as a baseline
environment variable. Service-specific security configuration is layered on top.

**Baseline (every service):**

| Variable | Value | Reason |
|----------|-------|--------|
| `DO_NOT_TRACK` | `1` | Disable vendor telemetry (#186) |

**Service-specific security** is documented in the service's Ansible role
defaults. Examples:

- Vault: `disable_mlock: false`, `IPC_LOCK` capability, file-backend encryption
- T3 Code: `T3_CHANNEL`, workspace isolation, no credential persistence in
  gitconfig

Network-level controls (firewall rules blocking telemetry endpoints) are
documented in the nftables role, not here.

### 6. Volume management

**Decision:** Named Docker volumes for persistent data. Coolify manages volume
lifecycle. Backup targets are NAS mounts.

**Rules:**

- Declare volumes in the compose file with explicit names
- One volume per data concern (e.g., `vault-data`, `vault-config`, `vault-logs`)
- Coolify's built-in backup covers volume snapshots
- Service-specific backup scripts write to NAS via Samba mount paths
- Do not bind-mount host directories for persistent data — named volumes are
  portable and backed up by Coolify

**Backup layering:**

| Layer | What | Managed by |
|-------|------|------------|
| Coolify backup | Coolify DB + volume snapshots | `deploy-coolify` role backup tasks |
| Service backup | Application-specific exports (Vault snapshots, DB dumps) | Service role backup tasks |
| NAS target | Both layers write to Peanut | Samba mount in backup scripts |

### 7. Post-deploy configuration

**Decision:** Ansible role fires only after Coolify reports the service healthy.
Wait-for-healthy pattern is mandatory before any configuration tasks.

**Sequence:**

```
Terraform apply
  └─ coolify_application created, Coolify starts building/deploying
  └─ coolify_environment_variable(s) set

Ansible playbook (post-deploy)
  └─ Wait for healthy (uri module, retry loop)
  └─ Initialize (first-run only, idempotent)
  └─ Configure (policies, engines, integrations)
  └─ Secrets provisioning (AppRole, tokens)
  └─ Backup setup (scripts, timers)
  └─ Verify (assertions on final state)
```

**Wait-for-healthy template** (from Vault role):

```yaml
- name: Wait for <service> to be reachable
  ansible.builtin.uri:
    url: "<health-endpoint>"
    method: GET
    status_code: [200]  # adjust per service
  register: _service_health
  until: _service_health.status is defined
  retries: 30
  delay: 5
```

Every service role must include a verify task file that asserts the service is in
its expected final state.

### 8. Terraform credentials flow through Ansible, not manual export

**Decision:** Ansible decrypts SOPS at runtime and injects Terraform credentials
as environment variables. No manual `sops -d` or `export` wrapper scripts.

**How it works:**

1. Ansible playbook `pre_tasks` loads SOPS-encrypted vars with
   `community.sops.load_vars` (see `ansible/playbooks/coolify.yml`)
2. Decrypted values (e.g., the Coolify API token) feed Terraform via
   `TF_VAR_coolify_token` in the Ansible task environment
3. Ansible calls `terraform plan`/`terraform apply` with those env vars set
4. No secrets touch disk in plaintext; no wrapper scripts needed

**Reference pattern** (`ansible/playbooks/coolify.yml` pre_tasks):

```yaml
pre_tasks:
  - name: Load SOPS-encrypted secrets
    community.sops.load_vars:
      file: "{{ playbook_dir }}/../../ansible/inventory/group_vars/server.sops.yml"
    no_log: true
    tags: [always]
```

**Rules:**

- Never create manual wrapper scripts that run `sops -d` and export credentials
- Never document bare `export COOLIFY_TOKEN=...` as a setup step
- All Terraform credentials originate from SOPS, decrypted by Ansible at runtime
- If a new credential is needed, add it to the SOPS file and load it in the
  playbook pre_tasks — do not add a separate decryption step

## Adding a New Coolify Service

Step-by-step checklist. Each step references the decision it implements.

### Step 1: Terraform — create application

Add to `terraform/coolify/`:

1. Create `<service>.tf` (one file per service, flat in `terraform/coolify/`)
2. Define `coolify_application` resource:
   - `name`: service name (kebab-case)
   - `project_uuid`: from existing `coolify_project` output
   - `environment_uuid`: from existing `coolify_project_environment` output
   - `server_uuid`: `local.localhost.uuid`
   - `build_pack`: `"dockercompose"` for compose-based, `"dockerfile"` for
     single-container
   - `git_repository`, `git_branch`, `base_directory` for Git-deployed apps
   - `docker_compose_location` for compose apps
   - `ports_exposes`: container port(s) for Traefik
   - `ports_mappings`: only if direct host access needed (document why)
   - `limits_memory`, `limits_cpus`: resource constraints
   - `instant_deploy`: `false` (deploy via pipeline, not on create)
3. Define `coolify_environment_variable` resources:
   - `DO_NOT_TRACK = 1` (always)
   - Service-specific env vars
4. Add outputs for the application UUID

### Step 2: Container definition

If the service uses a custom image or compose file:

1. Create `containers/<service>/docker-compose.yml`
2. Use environment variable substitution for versions (`${VERSION:-default}`)
3. Declare named volumes for persistent data
4. Include a healthcheck in the compose file
5. Join the `coolify` network when TLS routing is needed:
   ```yaml
   networks:
     coolify:
       external: true
   ```

For pre-built images (Vault, AdGuard), the compose file references the upstream
image directly.

### Step 3: Ansible — Traefik route

1. Create template: `ansible/roles/<role>/templates/<service>-router.yml.j2`
2. Follow the route file template from Decision 4
3. Add task to deploy the template to `{{ coolify_data_dir }}/proxy/dynamic/`
4. Gate on `coolify_tls_enabled`

### Step 4: Ansible — post-deploy role

Create or extend an Ansible role with these task files:

| File | Purpose | Required |
|------|---------|----------|
| `tasks/main.yml` | Orchestrates all task files with tags | Yes |
| `tasks/deploy.yml` | Traefik route + wait-for-healthy | Yes |
| `tasks/configure.yml` | First-run init + ongoing config | If service needs init |
| `tasks/backup.yml` | Backup script + systemd timer | If persistent data |
| `tasks/verify.yml` | Assertions on final state | Yes |
| `defaults/main.yml` | All variables with defaults | Yes |

**main.yml structure:**

```yaml
- name: Deploy <service> route and wait for healthy
  ansible.builtin.import_tasks: deploy.yml
  tags: [<service>, deploy]

- name: Configure <service>
  ansible.builtin.import_tasks: configure.yml
  tags: [<service>, configure]

- name: Configure <service> backup
  ansible.builtin.include_tasks:
    file: backup.yml
    apply:
      tags: [<service>, backup]
  tags: [<service>, backup]
  when: <service>_backup_enabled

- name: Verify <service> deployment
  ansible.builtin.import_tasks: verify.yml
  tags: [<service>, verify]
```

### Step 5: Wire into site.yml

Add the service role to `ansible/playbooks/site.yml` gated by an enable flag:

```yaml
- role: deploy-<service>
  when: <service>_enabled | default(false)
  tags: [<service>]
```

### Step 6: DNS

Add `<service>.home.lab` to AdGuard DNS rewrites (when AdGuard is deployed) or
document manual DNS entry. Traefik handles TLS via the wildcard cert.

## PR Review Checklist

When reviewing a Coolify service deployment PR, verify:

### Terraform

- [ ] Application resource uses correct project and environment UUIDs
- [ ] `build_pack` matches the deployment method
- [ ] `ports_exposes` lists only ports Traefik needs
- [ ] `ports_mappings` present only with documented justification
- [ ] `instant_deploy = false`
- [ ] `DO_NOT_TRACK=1` environment variable present
- [ ] Resource limits set (`limits_memory`, `limits_cpus`)
- [ ] No secrets in Terraform (use Vault references)

### Container

- [ ] No `container_name` override (Coolify manages)
- [ ] Hostname is service name, not machine name
- [ ] Named volumes for persistent data
- [ ] Healthcheck defined in compose
- [ ] `coolify` network joined (if Traefik routing needed)
- [ ] Image version pinned or parameterized

### Traefik route

- [ ] HTTPS router with `tls: {}`
- [ ] HTTP-to-HTTPS redirect middleware
- [ ] `loadBalancer` URL uses Docker hostname, not `localhost`
- [ ] WebSocket routes only if service needs them
- [ ] Gated on `coolify_tls_enabled`

### Ansible post-deploy

- [ ] Wait-for-healthy before any configuration
- [ ] Init tasks are idempotent (safe to re-run)
- [ ] Secrets come from Vault, not SOPS (new services)
- [ ] Backup script writes to NAS path
- [ ] Verify task asserts expected final state
- [ ] Role gated by enable flag in defaults

### Security

- [ ] No credentials in repository files
- [ ] `no_log: true` on tasks handling tokens/keys
- [ ] Telemetry disabled (`DO_NOT_TRACK=1`)
- [ ] Service-specific hardening documented in role defaults

## Service Mapping

How existing and planned services map to this pattern.

### Vault (reference implementation)

| Aspect | Current | Pattern-compliant | Migration needed |
|--------|---------|-------------------|------------------|
| Creation | Ansible `docker compose up` | Terraform `coolify_application` | Yes — move to TF |
| Compose file | Template in role + standalone in `containers/` | `containers/vault/docker-compose.yml` via Git deploy | Reconcile duplicates |
| Hostname | `vault` (correct) | `vault` | None |
| Port exposure | Host 8200 (init/unseal) | Host 8200 + Traefik | Correct |
| Traefik route | File-based `vault-router.yml.j2` | File-based | Compliant |
| Env vars | Inline in compose template | Terraform `coolify_environment_variable` | Move to TF |
| Post-deploy | Full role (init, unseal, KV, AppRole, backup) | Compliant | None |
| Verify | Assertions on health, init, seal status | Compliant | None |

**Migration:** Create `terraform/coolify/vault.tf` with
`coolify_application` resource. Remove `docker compose up` from
`deploy-vault/tasks/deploy.yml`. Keep all post-deploy tasks. Add `DO_NOT_TRACK=1`.

### T3 Code (PR #176, needs rework)

| Aspect | PR #176 | Pattern-compliant | Changes needed |
|--------|---------|-------------------|----------------|
| Creation | Ansible API calls | Terraform `coolify_application` | Rewrite creation layer |
| Hostname | `${T3_HOSTNAME}` = machine name | `t3-code` (service name) | Fix hostname var |
| Port exposure | Host 3773 (peer protocol) | Host 3773 + Traefik for web | Correct |
| Traefik route | File-based `t3-code-router.yml.j2` | File-based | Compliant |
| Env vars | Ansible API per-var | Terraform `coolify_environment_variable` | Move to TF |
| Telemetry | Not addressed | `DO_NOT_TRACK=1` | Add (#186) |
| Post-deploy | None yet | Needs role for workspace init | Create role |

**Migration:** Extract Terraform resource from PR #176's Ansible tasks. Fix
hostname to `t3-code`. Add `DO_NOT_TRACK=1`. Create minimal post-deploy role for
workspace bootstrap and health verification.

## Exceptions

Some services may need documented exceptions to this pattern:

- **AdGuard DNS:** Needs host ports 53/TCP and 53/UDP. Cannot use Traefik for
  DNS protocol. Web UI still routes through Traefik.
- **Game streaming (Sunshine/Moonlight):** Needs multiple host ports for video,
  audio, and control streams. Latency-sensitive protocols bypass Traefik.
- **NAS-integrated services:** May need additional bind mounts for Samba paths.
  Still use named volumes for service-internal data.

Document exceptions in the service's `defaults/main.yml` with a comment
referencing this document.
