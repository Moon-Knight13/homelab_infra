# Operator Patches

These patches modify harness-guarded files and must be applied manually.
Apply them from the repo root after checking out this branch.

## 1. Add secrets CI job

```bash
git apply operator-patches/ci-secrets-job.patch
```

## 2. Remove age-key-guard.sh (after my_claude_dev #641 is merged)

```bash
git apply operator-patches/remove-age-key-guard.patch
```

After applying both, commit and push:
```bash
git add -A && git commit -m "chore: apply operator patches for secrets PR"
```
