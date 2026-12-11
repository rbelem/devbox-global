#!/usr/bin/env bash
# Offline test for the update-flake HOLD skip.
#
# A HOLD file next to a flake means "do not auto-bump me": the npm-locked
# impeccable needs a regenerated package-lock for every release. The test
# gives a temp global an old yogurt flake and a HOLD, runs update-flake -a
# against the recorded fixtures, and asserts the flake was not rewritten.
#
# Usage: tests/update/hold.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/global/devbox.d"
cp -r "$REPO/devbox.d/yogurt" "$WORK/global/devbox.d/yogurt"
sed -i -E 's/version = "0\.3\.[0-9]+"/version = "0.3.111"/' "$WORK/global/devbox.d/yogurt/flake.nix"
printf 'Hold: test lock\n' > "$WORK/global/devbox.d/yogurt/HOLD"
printf '{"packages":{"path:devbox.d/yogurt":{}}}\n' > "$WORK/global/devbox.json"
printf 'yogurt\n' > "$WORK/enabled.txt"

if UPDATE_FLAKE_FIXTURES="$REPO/tests/detection/fixtures" \
   UPDATE_FLAKE_TEST_ROOT="$WORK/global" \
   UPDATE_FLAKE_ENABLED="$WORK/enabled.txt" \
   PATH="$REPO/tests/detection/fakebin:$PATH" \
   bash "$REPO/bin/update-flake" -a >"$WORK/out.txt" 2>&1; then
    :
else
    echo "FAIL: update-flake exited non-zero"
    cat "$WORK/out.txt" >&2
    exit 1
fi

if ! grep -q "hold: yogurt" "$WORK/out.txt"; then
    echo "FAIL: the hold was not reported"
    cat "$WORK/out.txt" >&2
    exit 1
fi

if ! grep -q 'version = "0.3.111"' "$WORK/global/devbox.d/yogurt/flake.nix"; then
    echo "FAIL: the held flake was rewritten"
    grep -n 'version =' "$WORK/global/devbox.d/yogurt/flake.nix" >&2
    exit 1
fi

printf 'all hold tests passed\n'
