#!/usr/bin/env python3
"""Merge a secret value into a YAML file without exposing the value to the shell.

Usage: merge-secret-yaml.py <secret-name> <value-file> <existing-yaml|""> <output-file>

Reads the secret value from <value-file>, merges it under <secret-name> into
<existing-yaml> (if non-empty), and writes the result to <output-file>. The
value never appears in process arguments, stdout, or stderr.
"""
import os
import sys

def main():
    if len(sys.argv) != 5:
        print("Usage: merge-secret-yaml.py <name> <value-file> <existing-yaml|''> <output>", file=sys.stderr)
        sys.exit(1)

    name = sys.argv[1]
    value_file = sys.argv[2]
    existing = sys.argv[3]
    output = sys.argv[4]

    with open(value_file, "r") as f:
        value = f.read()

    lines = []
    if existing and os.path.isfile(existing):
        with open(existing, "r") as f:
            for line in f:
                if not line.startswith(f"{name}:"):
                    lines.append(line)

    escaped = value.replace("\\", "\\\\").replace('"', '\\"')
    lines.append(f'{name}: "{escaped}"\n')

    fd = os.open(output, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        os.write(fd, "".join(lines).encode("utf-8"))
    finally:
        os.close(fd)

if __name__ == "__main__":
    main()
