#!/usr/bin/env bash
# Regression tests for tests/run-checks.sh itself.
#
# Usage: tests/checks-runner.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

# A hook in a linked worktree hands the checks an absolute GIT_DIR and other
# repository-selection variables. The runner must clear them before any test
# can run git in a throwaway directory.
git_dir="$(git -C "$REPO" rev-parse --absolute-git-dir)"
if out="$(GIT_DIR="$git_dir" GIT_WORK_TREE="$REPO" \
    GIT_INDEX_FILE="$git_dir/index" GIT_OBJECT_DIRECTORY="$git_dir/objects" \
    GIT_ALTERNATE_OBJECT_DIRECTORIES="$git_dir/objects/info/alternates" \
    bash "$REPO/tests/run-checks.sh" --check-git-env 2>&1)" &&
   grep -q 'run-checks: inherited git environment cleared' <<<"$out"; then
    ok "inherited git environment is cleared before checks run"
else
    bad "inherited git environment is cleared before checks run"
    printf '%s\n' "$out" >&2
fi

if (( failures > 0 )); then
    printf '%d checks-runner test(s) failed\n' "$failures" >&2
    exit 1
fi
printf 'all checks-runner tests passed\n'
