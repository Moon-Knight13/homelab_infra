---
name: homelab-secrets
description: >-
  Use when writing or changing Ansible roles, playbooks or templates that
  use a credential, or when adding, rotating or viewing a secret.
---

## Workflow

1. Agent runs `./scripts/sops-homelab.sh generate <name>` with `--type` and `--file` as needed.
2. Reference the secret by name only in Ansible vars, templates, and tasks.
3. PR. CI runs secret tests (throwaway keys, no real secrets).
4. Operator deploys: `ansible-playbook -i <inventory> ansible/playbooks/site.yml`.
5. Operator views values in an interactive terminal: `sops-homelab.sh show <category>`.

Values are regenerated, not copied, when the vault replaces SOPS. Names and the
generate command stay the same.

## no_log rules

Every task that touches a decrypted value MUST have `no_log: true`:
- `community.sops.load_vars` calls
- `ansible.builtin.template` where the template interpolates a secret
- `ansible.builtin.shell` / `command` / `raw` that consumes a secret
- `ansible.builtin.set_fact` that registers a secret value
- `ansible.builtin.user` with `password:`
- Any task whose `register:` output may contain a secret
- Loops (`loop:` / `with_items:`) over secret values

Templates that contain secrets: add `diff: false` on the template task (or use
`no_log: true`, which also suppresses diff). Otherwise `--diff` prints the
rendered content.

### Does -vvv or ANSIBLE_DEBUG leak no_log values?

`-vvv`: No. When `no_log: true` is set, Ansible replaces the entire result with
`"censored"` before callbacks see it. Verified by `tests/test-ansible-nolog.sh`.

`ANSIBLE_DEBUG=1`: **Yes, it can.** The Ansible FAQ states: "the use of the
no_log attribute does not prevent data from being shown when debugging Ansible
itself via the ANSIBLE_DEBUG environment variable." The logging docs confirm this.

`ANSIBLE_DISPLAY_ARGS_TO_STDOUT=True` (off by default) would also show task
arguments. Keep both defaults.

## Never

- Print, echo, or debug a secret value.
- Use `ansible.builtin.debug` on a variable containing a secret.
- Put a secret value in a command-line argument, commit message, or PR body.
- Run `sops-homelab.sh show`, `decrypt`, or `edit` — these require an interactive
  terminal and are operator-only.
- Set `ANSIBLE_DEBUG=1` or `ANSIBLE_DISPLAY_ARGS_TO_STDOUT=True` for real deploys.
- Store a secret in a non-SOPS file or an environment variable in the repo.

## PR checklist for changes touching secrets

- [ ] Every task handling a decrypted value has `no_log: true`.
- [ ] Templates with secrets use `no_log: true` or `diff: false`.
- [ ] New secrets created with `sops-homelab.sh generate`, not hand-typed.
- [ ] No secret values in stdout, stderr, or audit log (CI tests verify this).
- [ ] Registered results from secret tasks are not passed to `debug:`.
- [ ] `server.sops.yml` key list reviewed — any new key has a matching `no_log` task.
- [ ] Loops over secrets have `no_log: true` on the looping task.
- [ ] No `ANSIBLE_DEBUG=1` or `ANSIBLE_DISPLAY_ARGS_TO_STDOUT` set in playbook, inventory, or env.

CI static detection covers `community.sops.load_vars` tasks (tests 21/22) and
tasks referencing variables defined in `server.sops.yml` or mapped via role
defaults (`tests/test-nolog-audit.sh`). Whether an arbitrary task handles a
secret through Jinja2 filters or variable indirection depends on data flow that
a grep cannot trace. Use this checklist for manual review of those cases.

## Limits

- Decrypted values exist on the target host after deploy.
- This does not stop a compromised CI harness or agent from running `sops -d`
  if it has the age key (the opacity hooks are a safety net, not a boundary).
- When a vault replaces SOPS (CAP-8 Phase 2), values are regenerated in the new
  backend. Names and the generate command do not change.
