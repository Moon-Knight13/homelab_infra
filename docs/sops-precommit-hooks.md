# SOPS Pre-commit Hook Registration

Add the following to `.pre-commit-config.yaml` under the `local` repo hooks section.
This requires `CLAUDE_ALLOW_HARNESS_EDIT=1` or manual edit.

```yaml
      - id: sops-no-age-key
        name: Block age secret key commits
        entry: scripts/sops-precommit-checks.sh
        language: script
        types: [file]

      - id: sops-encrypted-check
        name: Block unencrypted .sops.yml files
        entry: scripts/sops-precommit-checks.sh
        language: script
        files: \.sops\.yml$
```

The hook script `scripts/sops-precommit-checks.sh` is already committed and tested.
It blocks:
- Files containing `AGE-SECRET-KEY-` pattern
- Files in `sops/age/keys.txt` paths
- `.sops.yml` files missing SOPS encryption metadata
