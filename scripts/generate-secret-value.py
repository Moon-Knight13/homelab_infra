#!/usr/bin/env python3
"""Generate a cryptographically random secret and write it to a file.

Usage: generate-secret-value.py <type> <length> <output-file>

Types:
  password  — alphanumeric + symbols, URL-safe
  token     — hex string (length is byte count, output is 2x hex chars)
  key       — base64-encoded random bytes
  diceware  — passphrase via generate-diceware.py (length ignored)

The value is written directly to <output-file> and never printed to
stdout or stderr. This script is called by sops-homelab.sh generate.
"""
import os
import secrets
import string
import subprocess
import sys

def generate_password(length):
    alphabet = string.ascii_letters + string.digits + "!@#$%^&*()-_=+"
    return "".join(secrets.choice(alphabet) for _ in range(length))

def generate_token(length):
    return secrets.token_hex(length)

def generate_key(length):
    import base64
    return base64.urlsafe_b64encode(secrets.token_bytes(length)).decode("ascii")

def generate_diceware():
    script_dir = os.path.dirname(os.path.abspath(__file__))
    gen = os.path.join(script_dir, "generate-diceware.py")
    result = subprocess.run(
        [sys.executable, gen],
        capture_output=True, text=True, timeout=10
    )
    if result.returncode != 0:
        print(f"ERROR: diceware generation failed: {result.stderr.strip()}", file=sys.stderr)
        sys.exit(1)
    return result.stdout

def main():
    if len(sys.argv) != 4:
        print("Usage: generate-secret-value.py <type> <length> <output-file>", file=sys.stderr)
        sys.exit(1)

    secret_type = sys.argv[1]
    try:
        length = int(sys.argv[2])
    except ValueError:
        print(f"ERROR: invalid length: {sys.argv[2]}", file=sys.stderr)
        sys.exit(1)
    output_file = sys.argv[3]

    generators = {
        "password": lambda: generate_password(length),
        "token": lambda: generate_token(length),
        "key": lambda: generate_key(length),
        "diceware": generate_diceware,
    }

    if secret_type not in generators:
        print(f"ERROR: unknown type '{secret_type}' — use: {', '.join(generators)}", file=sys.stderr)
        sys.exit(1)

    value = generators[secret_type]()

    fd = os.open(output_file, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        os.write(fd, value.encode("utf-8"))
    finally:
        os.close(fd)

if __name__ == "__main__":
    main()
