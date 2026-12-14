#!/usr/bin/env bash
# Repo conventions that the Nix files must satisfy.
#
# These are the rules that used to live as prose in README.md: every fetch is
# pinned, every devbox.d directory is either enabled or explicitly skipped, and
# no placeholder hash is left in a flake. The check is offline and read-only.
#
# Usage: tests/flake-conventions.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
cd "$REPO"

python3 - <<'PY'
from __future__ import annotations

import glob
import json
import os
import re
import sys

failures: list[str] = []


def fail(message: str) -> None:
    failures.append(message)


# devbox.json is JSONC: drop // comments, keep the ones inside strings.
text = open("devbox.json", encoding="utf-8").read()
pattern = re.compile(r'"(?:[^"\\]|\\.)*"|//[^\n]*')
cleaned = pattern.sub(lambda m: "" if m.group(0).startswith("//") else m.group(0), text)
packages = json.loads(cleaned).get("packages", {})

enabled = {
    key.split("devbox.d/", 1)[1].split("#", 1)[0]
    for key in packages
    if key.startswith("path:devbox.d/")
}
flake_dirs = {path.split("/")[1] for path in glob.glob("devbox.d/*/flake.nix")}
all_dirs = {path.split("/")[1] for path in glob.glob("devbox.d/*") if os.path.isdir(path)}
skipped = set(open("tests/detection/expected-skipped.txt", encoding="utf-8").read().split())

for name in sorted(enabled - flake_dirs):
    fail(f"devbox.json enables devbox.d/{name}, but devbox.d/{name}/flake.nix is missing")
for name in sorted(flake_dirs - enabled - skipped):
    fail(f"devbox.d/{name} is neither enabled in devbox.json nor listed in tests/detection/expected-skipped.txt")
for name in sorted(skipped - all_dirs):
    fail(f"tests/detection/expected-skipped.txt names {name}, but devbox.d/{name} is missing")

fetch_calls = (
    "fetchurl",
    "fetchzip",
    "fetchgit",
    "fetchFromGitHub",
    "fetchFromGitLab",
    "fetchFromSourcehut",
    "fetchTarball",
    "fetchsvn",
)
fake_prefix = "sha256-AAAA"

for path in sorted(glob.glob("devbox.d/*/flake.nix")):
    source = open(path, encoding="utf-8").read()
    if fake_prefix in source:
        fail(f"{path}: update-flake fake hash prefix {fake_prefix}")
    for call in fetch_calls:
        for match in re.finditer(r"\b" + call + r"\s*\{", source):
            depth = 1
            index = match.end()
            while index < len(source) and depth:
                if source[index] == "{":
                    depth += 1
                elif source[index] == "}":
                    depth -= 1
                index += 1
            block = source[match.start():index]
            pinned = re.search(r"\b(?:hash|sha256)\s*=", block) or re.search(
                r"\binherit\b[^;]*\bhash\b", block
            )
            if not pinned:
                fail(f"{path}: {call} without a pinned hash")

if failures:
    for failure in failures:
        print(f"FAIL {failure}", file=sys.stderr)
    sys.exit(1)

print("OK: every fetch is pinned, every devbox.d directory is accounted for")
PY
