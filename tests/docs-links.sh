#!/usr/bin/env bash
# Every local path a document names must exist.
#
# The docs are short on purpose. This keeps a link or a command reference from
# outliving the file it names, without asking a reviewer to remember the list.
#
# Usage: tests/docs-links.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
cd "$REPO"

python3 - <<'PY'
from __future__ import annotations

import glob
import os
import re
import sys

DOCS = [
    doc
    for doc in ["AGENTS.md", "README.md", *glob.glob("docs/*.md"), "tests/detection/README.md"]
    if os.path.exists(doc)
]
failures: list[str] = []


def check(doc: str, target: str, *, relative_to_doc: bool) -> None:
    target = target.split("#", 1)[0].strip()
    if not target or "://" in target or target.startswith(("~", "/")):
        return
    if any(char in target for char in "*?$<>"):
        return
    base = os.path.dirname(doc) if relative_to_doc else "."
    path = os.path.normpath(os.path.join(base, target))
    if not os.path.exists(path):
        failures.append(f"{doc}: {target} does not exist")


for doc in DOCS:
    text = open(doc, encoding="utf-8").read()
    for match in re.finditer(r"\[[^\]]*\]\(([^)]+)\)", text):
        check(doc, match.group(1), relative_to_doc=True)
    for match in re.finditer(r"`((?:bin|tests|docs)/[A-Za-z0-9_./-]+)`", text):
        check(doc, match.group(1), relative_to_doc=False)

if failures:
    for failure in failures:
        print(f"FAIL {failure}", file=sys.stderr)
    sys.exit(1)

print(f"OK: every local path named by {len(DOCS)} documents exists")
PY
