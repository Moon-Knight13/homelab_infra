#!/usr/bin/env bash
set -euo pipefail

SCHEMA="${1:-schemas/service-manifest.schema.json}"
MANIFESTS_DIR="${2:-manifests}"

if ! command -v python3 &>/dev/null; then
  echo "ERROR: python3 required" >&2
  exit 1
fi

python3 -c "import jsonschema" 2>/dev/null || {
  echo "ERROR: pip install jsonschema pyyaml" >&2
  exit 1
}

python3 - "$SCHEMA" "$MANIFESTS_DIR" <<'PYEOF'
import json, sys, pathlib, yaml, jsonschema

schema_path = pathlib.Path(sys.argv[1])
manifests_dir = pathlib.Path(sys.argv[2])

with open(schema_path) as f:
    schema = json.load(f)

errors = 0
checked = 0

for manifest_file in sorted(manifests_dir.glob("*.yml")):
    checked += 1
    with open(manifest_file) as f:
        try:
            manifest = yaml.safe_load(f)
        except yaml.YAMLError as e:
            print(f"FAIL {manifest_file.name}: YAML parse error: {e}")
            errors += 1
            continue

    validator = jsonschema.Draft202012Validator(schema)
    file_errors = list(validator.iter_errors(manifest))
    if file_errors:
        for err in file_errors:
            path = ".".join(str(p) for p in err.absolute_path) or "(root)"
            print(f"FAIL {manifest_file.name}: {path}: {err.message}")
        errors += 1
    else:
        print(f"  OK {manifest_file.name}")

print(f"\n{checked} manifests checked, {errors} failed")
sys.exit(1 if errors else 0)
PYEOF
