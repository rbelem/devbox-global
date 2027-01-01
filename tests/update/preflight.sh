#!/usr/bin/env bash
# Offline test for the update-flake GitHub preflight.
#
# A transient gh API failure is retried; three failures in a row still fail
# with a clear message. The detector fixtures and fake devbox keep it offline.
#
# Usage: tests/update/preflight.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/update-flake-preflight.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

mkdir -p "$WORK/global" "$WORK/bin"
printf '{"packages":{}}\n' > "$WORK/global/devbox.json"
: > "$WORK/enabled.txt"

cat > "$WORK/bin/gh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$GH_LOG"
if [[ "${GH_FAIL:-}" == "always" || ( "${GH_FAIL:-}" == "once" && ! -f "$GH_LOG.failed" ) ]]; then
    touch "$GH_LOG.failed"
    echo "gh: temporary API failure" >&2
    exit 1
fi
exec "$DETECTION_FAKE_GH" "$@"
SH
chmod +x "$WORK/bin/gh"

run_update_flake() {
    local fail="${1:-}"
    GH_FAIL="$fail" GH_LOG="$WORK/gh.log" \
        DETECTION_FAKE_GH="$REPO/tests/detection/fakebin/gh" \
        UPDATE_FLAKE_FIXTURES="$REPO/tests/detection/fixtures" \
        UPDATE_FLAKE_TEST_ROOT="$WORK/global" \
        UPDATE_FLAKE_ENABLED="$WORK/enabled.txt" \
        UPDATE_FLAKE_RETRY_DELAY=0 \
        PATH="$WORK/bin:$REPO/tests/detection/fakebin:$PATH" \
        bash "$REPO/bin/update-flake" -a
}

: > "$WORK/gh.log"
if run_update_flake once >"$WORK/once.out" 2>&1; then
    if [[ "$(grep -c '^api user$' "$WORK/gh.log")" == 2 ]]; then
        ok "a transient gh API failure is retried"
    else
        bad "a transient gh API failure is retried"
        cat "$WORK/gh.log" >&2
    fi
else
    bad "a transient gh API failure is retried"
    cat "$WORK/once.out" >&2
fi

: > "$WORK/gh.log"
rm -f "$WORK/gh.log.failed"
if run_update_flake always >"$WORK/always.out" 2>&1; then
    bad "persistent gh API failures fail the preflight"
else
    if [[ "$(grep -c '^api user$' "$WORK/gh.log")" == 3 ]] &&
       grep -q "gh is not authenticated" "$WORK/always.out"; then
        ok "persistent gh API failures fail the preflight"
    else
        bad "persistent gh API failures fail the preflight"
        cat "$WORK/always.out" >&2
    fi
fi

if (( failures > 0 )); then
    printf '%d preflight test(s) failed\n' "$failures" >&2
    exit 1
fi
printf 'all preflight tests passed\n'
