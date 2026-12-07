#!/usr/bin/env bash
# bin/repo-stats must report the counts it claims to report.
#
# Usage: tests/repo-stats.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
cd "$REPO"

out="$(bin/repo-stats)"
for key in derivations enabled registry nix_lines bin_scripts commits; do
    if ! grep -qE "^${key} [0-9]+$" <<<"$out"; then
        echo "FAIL repo-stats: missing or non-numeric ${key}" >&2
        echo "$out" >&2
        exit 1
    fi
done

derivations="$(awk '$1 == "derivations" { print $2 }' <<<"$out")"
actual="$(find devbox.d -mindepth 2 -maxdepth 2 -name flake.nix | wc -l)"
if [[ "$derivations" != "$actual" ]]; then
    echo "FAIL repo-stats: derivations=$derivations, expected $actual" >&2
    exit 1
fi

echo "OK: repo-stats reports the current counts"
