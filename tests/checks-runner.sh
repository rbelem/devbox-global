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

# The hook uses --quiet so passing checks do not flood the agent's context.
# The probe exercises both the pass and fail paths through the runner's own
# run() helper without re-running the whole suite.
if quiet_out="$(bash "$REPO/tests/run-checks.sh" --check-quiet 2>&1)"; then
    if grep -q '^ok   probe pass$' <<<"$quiet_out" &&
       ! grep -q 'probe-pass-output' <<<"$quiet_out" &&
       grep -q '^FAIL probe fail$' <<<"$quiet_out" &&
       grep -q 'probe-fail-output' <<<"$quiet_out" &&
       grep -q 'run-checks: quiet check passed' <<<"$quiet_out"; then
        ok "quiet mode hides passing output and prints failures"
    else
        bad "quiet mode hides passing output and prints failures"
        printf '%s\n' "$quiet_out" >&2
    fi
else
    bad "quiet mode check exits 0"
    printf '%s\n' "$quiet_out" >&2
fi

if (( failures > 0 )); then
    printf '%d checks-runner test(s) failed\n' "$failures" >&2
    exit 1
fi
printf 'all checks-runner tests passed\n'
