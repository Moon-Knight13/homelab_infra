#!/usr/bin/env python3
"""Generate a secret and write it encrypted into a SOPS file.

All plaintext lives only in process memory — no plaintext temp files.
Ciphertext is written atomically (temp + rename); failure leaves the
original file untouched.
"""
import argparse
import base64
import os
import re
import secrets
import string
import subprocess
import sys
import tempfile

try:
    import yaml
except ImportError:
    print("ERROR: PyYAML required (pip install pyyaml or apt install python3-yaml)",
          file=sys.stderr)
    sys.exit(1)


def generate_value(secret_type, length):
    if secret_type == "password":
        alphabet = string.ascii_letters + string.digits + "!@#$%^&*()-_=+"
        return "".join(secrets.choice(alphabet) for _ in range(length))
    if secret_type == "token":
        return secrets.token_hex(length)
    if secret_type == "key":
        return base64.urlsafe_b64encode(secrets.token_bytes(length)).decode()
    if secret_type == "diceware":
        script_dir = os.path.dirname(os.path.abspath(__file__))
        r = subprocess.run(
            [sys.executable, os.path.join(script_dir, "generate-diceware.py")],
            capture_output=True, text=True, timeout=10,
        )
        if r.returncode != 0:
            raise RuntimeError(f"diceware: {r.stderr.strip()}")
        return r.stdout
    raise ValueError(f"unknown type: {secret_type}")


def find_sops_config(target_path):
    d = os.path.dirname(os.path.abspath(target_path))
    while d != os.path.dirname(d):
        c = os.path.join(d, ".sops.yaml")
        if os.path.isfile(c):
            return c
        d = os.path.dirname(d)
    return None


def main():
    p = argparse.ArgumentParser()
    p.add_argument("name")
    p.add_argument("--file", default="ansible/inventory/group_vars/server.sops.yml")
    p.add_argument("--type", default="password",
                   choices=["password", "token", "key", "diceware"])
    p.add_argument("--length", type=int, default=32)
    p.add_argument("--rotate", action="store_true")
    a = p.parse_args()

    if not re.match(r"^[a-zA-Z_][a-zA-Z0-9_]*$", a.name):
        print(f"ERROR: secret name must match [a-zA-Z_][a-zA-Z0-9_]* — got: {a.name}",
              file=sys.stderr)
        sys.exit(1)
    if not 8 <= a.length <= 128:
        print(f"ERROR: --length must be 8-128 — got: {a.length}", file=sys.stderr)
        sys.exit(1)

    existing = {}
    if os.path.isfile(a.file):
        with open(a.file) as f:
            raw = f.read()
        if raw.strip() and re.search(r"^sops:", raw, re.MULTILINE):
            r = subprocess.run(["sops", "-d", a.file], capture_output=True, text=True)
            if r.returncode != 0:
                print(f"ERROR: decrypt failed: {r.stderr.strip()}", file=sys.stderr)
                sys.exit(1)
            loaded = yaml.safe_load(r.stdout)
        elif raw.strip():
            loaded = yaml.safe_load(raw)
        else:
            loaded = None
        if isinstance(loaded, dict):
            existing = loaded

        if a.name in existing and not a.rotate:
            print(f"ERROR: secret '{a.name}' already exists in {a.file}. "
                  "Use --rotate to replace.", file=sys.stderr)
            sys.exit(1)

    existing[a.name] = generate_value(a.type, a.length)

    yaml_text = yaml.dump(existing, default_flow_style=False,
                          allow_unicode=True, sort_keys=False)
    abs_target = os.path.abspath(a.file)
    cmd = ["sops", "-e", "--filename-override", abs_target,
           "--input-type", "yaml", "--output-type", "yaml"]
    config = find_sops_config(abs_target)
    if config:
        cmd += ["--config", config]
    cmd.append("/dev/stdin")

    r = subprocess.run(cmd, input=yaml_text, capture_output=True, text=True)
    if r.returncode != 0:
        print(f"ERROR: encryption failed: {r.stderr.strip()}", file=sys.stderr)
        sys.exit(1)

    target_dir = os.path.dirname(abs_target) or "."
    os.makedirs(target_dir, exist_ok=True)
    fd = tmp_path = None
    try:
        fd, tmp_path = tempfile.mkstemp(dir=target_dir, prefix=".sops-tmp-")
        os.write(fd, r.stdout.encode("utf-8"))
        os.fdatasync(fd)
        os.close(fd)
        fd = None
        os.rename(tmp_path, abs_target)
    except BaseException:
        if fd is not None:
            os.close(fd)
        if tmp_path and os.path.exists(tmp_path):
            os.unlink(tmp_path)
        raise

    print(f"generated: {a.name} in {os.path.basename(a.file)}")


if __name__ == "__main__":
    main()
