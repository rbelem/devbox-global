#!/usr/bin/env bash
# Offline test for bin/refresh-detection.
#
# The tool is run against a throwaway checkout with a one-row contract and a
# one-flake fixture. The detector is not run (--detector-output) and the
# fixture is not fetched (--no-capture), so the test is deterministic. The
# real oracle.py still validates the rewritten contract.
#
# Usage: tests/detection/refresh-contract.sh
set -euo pipefail

# A caller such as a pre-commit hook may point git at an outer repository;
# the throwaway repo below must use its own git environment.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
TOOL="$REPO/bin/refresh-detection"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

write_fixture() {
    local latest="$1" path="$2"
    cat > "$path" <<JSON
{
  "default_branch": "main",
  "repo": "FrigadeHQ/yogurt",
  "releases": [
    {"tag_name": "v$latest", "prerelease": false, "published_at": "2026-12-07T00:00:00Z", "assets": []},
    {"tag_name": "v0.3.111", "prerelease": false, "published_at": "2026-12-06T00:00:00Z", "assets": []}
  ],
  "tags": ["v$latest", "v0.3.111"],
  "tag_dates": {}
}
JSON
}

write_contract() {
    local installed="$1" latest="$2" status="$3" path="$4"
    cat > "$path" <<TSV
# Contract for the refresh-detection test.
flake	repo	kind	prefix	major	installed	latest	status
yogurt	FrigadeHQ/yogurt	asset	v	0	$installed	$latest	$status
TSV
}

make_case() {
    CASE="$WORK/case"
    rm -rf "$CASE"
    mkdir -p "$CASE/tests/detection/fixtures" "$CASE/devbox.d/yogurt"
    cp "$REPO/tests/detection/oracle.py" "$CASE/tests/detection/oracle.py"
    printf '{ }\n' > "$CASE/devbox.d/yogurt/flake.nix"
    write_fixture 0.3.112 "$CASE/tests/detection/fixtures/FrigadeHQ__yogurt.json"
    write_contract 0.3.111 0.3.111 "✓" "$CASE/tests/detection/expected.tsv"
    cat > "$WORK/detector.tsv" <<'TSV'
#flake	repo	origin	kind	prefix	major	installed_raw	installed	latest	relation	reason	upstream	fork_suffix	branch	input	version_source	manifest
yogurt	FrigadeHQ/yogurt	FrigadeHQ/yogurt	asset	v	0	0.3.112	0.3.112	0.3.112	up-to-date	-	-	-	-	-	attr	-
TSV
}

run_tool() {
    "$TOOL" --repo-root "$CASE" --detection-dir "$CASE/tests/detection" \
        --detector-output "$WORK/detector.tsv" --no-capture --no-verify "$@"
}

contract_line() {
    grep '^yogurt' "$CASE/tests/detection/expected.tsv"
}

# -- a refreshed fixture moves the contract to the new version -------------
make_case
if run_tool yogurt >"$WORK/out.txt" 2>"$WORK/err.txt"; then
    ok "refresh exits 0"
else
    bad "refresh exits 0"
    cat "$WORK/err.txt" >&2
fi
if contract_line | grep -q $'0.3.112\t0.3.112\t✓'; then
    ok "the contract row carries the new version"
else
    bad "the contract row carries the new version"
    contract_line >&2
fi
if python3 "$CASE/tests/detection/oracle.py" >/dev/null 2>&1; then
    ok "the oracle accepts the refreshed contract"
else
    bad "the oracle accepts the refreshed contract"
fi

# -- dry run writes nothing ------------------------------------------------
make_case
before="$(cat "$CASE/tests/detection/expected.tsv")"
run_tool --dry-run yogurt >/dev/null 2>&1 || true
after="$(cat "$CASE/tests/detection/expected.tsv")"
[[ "$before" == "$after" ]] && ok "dry run leaves the contract alone" || bad "dry run leaves the contract alone"

# -- --changed finds the flake from the checkout ---------------------------
make_case
printf '{ version = "0.3.111"; }\n' > "$CASE/devbox.d/yogurt/flake.nix"
mkdir -p "$CASE/devbox.d/disabled"
printf '{ version = "0.1.0"; }\n' > "$CASE/devbox.d/disabled/flake.nix"
git -C "$CASE" init -q -b main
git -C "$CASE" add .
git -C "$CASE" -c user.name=test -c user.email=test@example.invalid commit -q -m initial
printf '{ version = "0.3.112"; }\n' > "$CASE/devbox.d/yogurt/flake.nix"
printf '{ version = "0.2.0"; }\n' > "$CASE/devbox.d/disabled/flake.nix"
if run_tool --changed >"$WORK/changed.txt" 2>"$WORK/changed.err"; then
    ok "--changed exits 0"
else
    bad "--changed exits 0"
    cat "$WORK/changed.err" >&2
fi
if contract_line | grep -q $'0.3.112\t0.3.112\t✓'; then
    ok "--changed refreshes the bumped flake"
else
    bad "--changed refreshes the bumped flake"
    contract_line >&2
fi
if grep -q "not enabled, skipping: disabled" "$WORK/changed.txt"; then
    ok "--changed skips a disabled flake"
else
    bad "--changed skips a disabled flake"
    cat "$WORK/changed.txt" >&2
fi
if run_tool disabled >/dev/null 2>&1; then
    bad "an explicit unknown flake is refused"
else
    ok "an explicit unknown flake is refused"
fi

# -- a version ahead of the fixture is marked, not hidden -----------------
make_case
write_fixture 0.3.111 "$CASE/tests/detection/fixtures/FrigadeHQ__yogurt.json"
run_tool yogurt >/dev/null 2>&1 || true
if contract_line | grep -q $'0.3.112\t0.3.111\t↑'; then
    ok "a version ahead of the fixture is marked ahead"
else
    bad "a version ahead of the fixture is marked ahead"
    contract_line >&2
fi

# -- a detector reason is rendered as a status suffix ----------------------
make_case
cat > "$WORK/detector.tsv" <<'TSV'
#flake	repo	origin	kind	prefix	major	installed_raw	installed	latest	relation	reason	upstream	fork_suffix	branch	input	version_source	manifest
yogurt	FrigadeHQ/yogurt	FrigadeHQ/yogurt	asset	v	0	0.3.112	0.3.112	0.3.112	up-to-date	pre	-	-	-	-	attr	-
TSV
if run_tool yogurt >"$WORK/pre.txt" 2>"$WORK/pre.err"; then
    ok "refresh with a detector reason exits 0"
else
    bad "refresh with a detector reason exits 0"
    cat "$WORK/pre.err" >&2
fi
if contract_line | grep -q $'0.3.112\t0.3.112\t✓ (pre)'; then
    ok "the contract row carries the detector reason suffix"
else
    bad "the contract row carries the detector reason suffix"
    contract_line >&2
fi
if python3 "$CASE/tests/detection/oracle.py" >/dev/null 2>&1; then
    ok "the oracle accepts a contract row with a reason suffix"
else
    bad "the oracle accepts a contract row with a reason suffix"
fi

if (( failures > 0 )); then
    printf '%d refresh-detection test(s) failed\n' "$failures" >&2
    exit 1
fi
printf 'all refresh-detection tests passed\n'
