#!/usr/bin/env bash
# The checks this repo runs, in one place. The list is the `run` calls below.
#
# .githooks/pre-commit (the fast local signal) and
# .github/workflows/checks.yml (the gate on every push and PR) both call this
# script, so the local and the CI policy cannot drift apart.
#
# The flake lint has a ratchet: a parse or nixfmt error always fails, a statix
# finding fails only outside tests/known-lint-findings.txt. The findings in
# that list are pre-existing; a new one is a regression.
set -uo pipefail

cd "$(git rev-parse --show-toplevel)" || exit 1

# A pre-commit hook passes repository selection variables (GIT_DIR is absolute
# in a linked worktree). Tests that create throwaway git repos must not inherit
# them, or their git commands operate on this checkout instead. Clear them once
# for every check here, before any test runs.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY \
    GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_COMMON_DIR GIT_PREFIX GIT_NAMESPACE \
    GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM

if [[ "${1:-}" == "--check-git-env" ]]; then
    for name in GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY \
        GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_COMMON_DIR GIT_PREFIX GIT_NAMESPACE \
        GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM; do
        if [[ -n "${!name:-}" ]]; then
            echo "run-checks: inherited $name survived" >&2
            exit 1
        fi
    done
    echo "run-checks: inherited git environment cleared"
    exit 0
fi

status=0

run() {
    local name="$1"
    shift
    echo "--- $name"
    if "$@"; then
        echo "--- $name: ok"
    else
        echo "--- $name: FAILED" >&2
        status=1
    fi
}

run "detection contract" bash tests/detection/run.sh
run "detection heuristics" bash tests/detection/heuristics.sh
run "detection oracle" python3 tests/detection/oracle.py
run "detection refresh" bash tests/detection/refresh-contract.sh
run "version spelling" bash tests/update/version-spelling.sh
run "hash resolution" bash tests/update/hash-resolution.sh
run "duplicate variants" bash tests/update/duplicate-target.sh
run "hold" bash tests/update/hold.sh
run "auto-hold" bash tests/update/auto-hold.sh
run "config-sync" bash tests/config-sync.sh
run "disable-package" bash tests/disable-package.sh
run "usage profile" bash tests/usage/usage-profile.sh
run "system update" bash tests/usage/system-update.sh
run "checks runner" bash tests/checks-runner.sh
run "user services" bash tests/user-services.sh
run "process-compose hc" bash tests/process-compose-hc.sh
run "setup-devbox-bashrc" bash tests/setup-devbox-bashrc.sh
run "setup-devbox-scrub" bash tests/setup-devbox-scrub.sh
run "setup-secrets-service" bash tests/setup-secrets-service.sh
run "flake conventions" bash tests/flake-conventions.sh
run "doc links" bash tests/docs-links.sh
run "repo stats" bash tests/repo-stats.sh

# The flake lint. The findings per file come out of vet-flakes as
# "FAIL <file>" followed by "  statix: ...", "  nixfmt: ..." or "  parse: ..."
# lines.
lint_findings() {
    local kind="$1"
    bash bin/vet-flakes 2>&1 \
        | sed -e 's/\x1b\[[0-9;]*m//g' \
        | awk -v kind="$kind:" '
            /^FAIL /{ file = $2; next }
            /^  (statix|nixfmt|parse):/ { if (file != "" && $1 == kind) print file }
        ' | sort -u
}

if command -v statix >/dev/null 2>&1 && command -v nix-instantiate >/dev/null 2>&1; then
    echo "--- flake lint"
    parse_failures="$(lint_findings parse)"
    fmt_failures="$(lint_findings nixfmt)"
    statix_failures="$(lint_findings statix)"
    new_statix=""
    while read -r file; do
        [[ -z "$file" ]] && continue
        if ! grep -qxF "$file" tests/known-lint-findings.txt; then
            new_statix="$new_statix$file"$'\n'
        fi
    done <<< "$statix_failures"

    if [[ -n "$parse_failures" || -n "$fmt_failures" || -n "$new_statix" ]]; then
        echo "--- flake lint: FAILED" >&2
        [[ -n "$parse_failures" ]] && printf '    parse error: %s\n' $parse_failures >&2
        [[ -n "$fmt_failures" ]] && printf '    unformatted: %s\n' $fmt_failures >&2
        [[ -n "$new_statix" ]] && printf '    new statix finding: %s\n' $new_statix >&2
        status=1
    else
        echo "--- flake lint: ok (only known findings)"
    fi
else
    echo "--- flake lint: statix or nix unavailable - skipped" >&2
fi

exit $status
