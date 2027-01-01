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
#
# Usage: tests/run-checks.sh [--quiet]
#   --quiet  print one ok/FAIL line per check and capture passing test output
#            (failures still print their full output); the hook uses this so a
#            commit does not flood an agent's context with ~700 lines.
set -uo pipefail

cd "$(git rev-parse --show-toplevel)" || exit 1

# A pre-commit hook passes repository selection variables (GIT_DIR is absolute
# in a linked worktree). Tests that create throwaway git repos must not inherit
# them, or their git commands operate on this checkout instead. Clear them once
# for every check here, before any test runs.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY \
    GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_COMMON_DIR GIT_PREFIX GIT_NAMESPACE \
    GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM

MODE=run
QUIET=false
while (( $# > 0 )); do
    case "$1" in
        -q|--quiet) QUIET=true; shift ;;
        --check-git-env) MODE=check-git-env; shift ;;
        --check-quiet) MODE=check-quiet; QUIET=true; shift ;;
        *) echo "usage: tests/run-checks.sh [--quiet]" >&2; exit 2 ;;
    esac
done

status=0

run() {
    local name="$1"
    shift
    if $QUIET; then
        local output rc
        output="$("$@" 2>&1)"
        rc=$?
        if (( rc == 0 )); then
            printf 'ok   %s\n' "$name"
        else
            printf 'FAIL %s\n' "$name" >&2
            [[ -n "$output" ]] && printf '%s\n' "$output" >&2
            status=1
        fi
        return 0
    fi
    echo "--- $name"
    if "$@"; then
        echo "--- $name: ok"
    else
        echo "--- $name: FAILED" >&2
        status=1
    fi
}

# Internal self-checks driven by tests/checks-runner.sh.
if [[ "$MODE" == "check-git-env" ]]; then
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
if [[ "$MODE" == "check-quiet" ]]; then
    run "probe pass" bash -c 'printf "probe-pass-output\n"'
    run "probe fail" bash -c 'printf "probe-fail-output\n" >&2; exit 1'
    if [[ "$status" != 1 ]]; then
        echo "run-checks: quiet failure probe did not record a failure" >&2
        exit 1
    fi
    echo "run-checks: quiet check passed"
    exit 0
fi

run "detection contract" bash tests/detection/run.sh
run "detection heuristics" bash tests/detection/heuristics.sh
run "detection oracle" python3 tests/detection/oracle.py
run "detection refresh" bash tests/detection/refresh-contract.sh
run "version spelling" bash tests/update/version-spelling.sh
run "preflight" bash tests/update/preflight.sh
run "hash resolution" bash tests/update/hash-resolution.sh
run "duplicate variants" bash tests/update/duplicate-target.sh
run "hold" bash tests/update/hold.sh
run "auto-hold" bash tests/update/auto-hold.sh
run "config-sync" bash tests/config-sync.sh
run "disable-package" bash tests/disable-package.sh
run "usage profile" bash tests/usage/usage-profile.sh
run "system update" bash tests/usage/system-update.sh
run "rebuild output" bash tests/usage/rebuild-output.sh
run "push auth" bash tests/usage/push-auth.sh
run "github token fallback" bash tests/usage/github-token-fallback.sh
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
    $QUIET || echo "--- flake lint"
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
        if $QUIET; then echo "FAIL flake lint" >&2; else echo "--- flake lint: FAILED" >&2; fi
        [[ -n "$parse_failures" ]] && printf '    parse error: %s\n' $parse_failures >&2
        [[ -n "$fmt_failures" ]] && printf '    unformatted: %s\n' $fmt_failures >&2
        [[ -n "$new_statix" ]] && printf '    new statix finding: %s\n' $new_statix >&2
        status=1
    elif $QUIET; then
        echo "ok   flake lint"
    else
        echo "--- flake lint: ok (only known findings)"
    fi
else
    echo "--- flake lint: statix or nix unavailable - skipped" >&2
fi

exit $status
