#!/usr/bin/env python3
"""Generate a diceware-style passphrase from /usr/share/dict/words.

Output: a single passphrase on stdout, no trailing newline.

Word selection: 4-8 lowercase alpha chars only.
Format: 5 capitalised words joined by random separators + 1-2 digit suffix.
Entropy: ~80+ bits (log2(~20k^5 * 5^4 * 100) ≈ 86 bits).
"""
import secrets
import re
import sys

WORD_FILE = "/usr/share/dict/words"
SEPARATORS = ["-", "$", "#", "@", "!"]
WORD_COUNT = 5

def load_words():
    try:
        with open(WORD_FILE) as f:
            return [w.strip() for w in f if re.match(r"^[a-z]{4,8}$", w.strip())]
    except FileNotFoundError:
        print(f"ERROR: {WORD_FILE} not found — install wamerican or wordlist package", file=sys.stderr)
        sys.exit(1)

def generate():
    words = load_words()
    if len(words) < 1000:
        print(f"ERROR: only {len(words)} eligible words — need at least 1000", file=sys.stderr)
        sys.exit(1)
    parts = [secrets.choice(words).capitalize() for _ in range(WORD_COUNT)]
    seps = [secrets.choice(SEPARATORS) for _ in range(WORD_COUNT - 1)]
    phrase = "".join(p + s for p, s in zip(parts[:-1], seps)) + parts[-1]
    phrase += str(secrets.randbelow(100))
    return phrase

if __name__ == "__main__":
    print(generate(), end="")
