#!/usr/bin/env bash
# Offline test for bin/config-sync --delete (mirror).
#
# A forward sync that only copies leaves a file the repo deleted alive in the
# live copy; the next reverse sync can then resurrect it. --delete makes the
# destination a mirror of the source for the synced items. The test builds a
# throwaway repo and global copy, syncs with --delete, and checks an
# extra bin/ file and a stale HOLD are gone; without the flag they survive.
#
# Usage: tests/config-sync.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

make_pair() {
    rm -rf "$WORK/repo" "$WORK/global"
    mkdir -p "$WORK/repo/bin" "$WORK/repo/devbox.d/pkg" "$WORK/global"
    printf '{"packages":{}}\n' > "$WORK/repo/devbox.json"
    printf '{"locked":false}\n' > "$WORK/repo/devbox.lock"
    printf '#!/bin/sh\nexit 0\n' > "$WORK/repo/bin/tool"
    chmod +x "$WORK/repo/bin/tool"
    printf '{ }\n' > "$WORK/repo/devbox.d/pkg/flake.nix"
    cp -a "$WORK/repo/." "$WORK/global/"
}

sync() {
    CONFIG_SYNC_REPO_DIR="$WORK/repo" CONFIG_SYNC_GLOBAL_DIR="$WORK/global" \
        bash "$REPO/bin/config-sync" "$@" >"$WORK/out.txt" 2>&1 || {
            cat "$WORK/out.txt" >&2
            return 1
        }
}

make_pair
printf 'stale\n' > "$WORK/global/bin/stale"
printf 'Hold: stale\n' > "$WORK/global/devbox.d/pkg/HOLD"
printf '{"locked":true}\n' > "$WORK/global/devbox.lock"
if sync --sync --delete; then
    ok "mirror sync exits 0"
else
    bad "mirror sync exits 0"
fi
[[ ! -e "$WORK/global/bin/stale" ]] && ok "an extra destination file is removed" || bad "an extra destination file is removed"
[[ ! -e "$WORK/global/devbox.d/pkg/HOLD" ]] && ok "a stale HOLD is removed" || bad "a stale HOLD is removed"
[[ -x "$WORK/global/bin/tool" ]] && ok "the source file is copied" || bad "the source file is copied"
grep -q '"locked":false' "$WORK/global/devbox.lock" && ok "the lockfile is forward-synced" || bad "the lockfile is forward-synced"

make_pair
printf 'keep\n' > "$WORK/global/bin/keep"
if sync --sync; then
    ok "plain sync exits 0"
else
    bad "plain sync exits 0"
fi
[[ -e "$WORK/global/bin/keep" ]] && ok "a plain sync keeps destination-only files" || bad "a plain sync keeps destination-only files"

make_pair
printf '{"locked":true}\n' > "$WORK/global/devbox.lock"
if sync --reverse --sync; then
    ok "reverse sync exits 0"
else
    bad "reverse sync exits 0"
fi
grep -q '"locked":true' "$WORK/repo/devbox.lock" && ok "the lockfile is reverse-synced" || bad "the lockfile is reverse-synced"

if (( failures > 0 )); then
    printf '%d config-sync test(s) failed\n' "$failures" >&2
    exit 1
fi
printf 'all config-sync tests passed\n'
