#!/usr/bin/env bash
# Offline test for update-flake's auto-hold on unresolved hashes.
#
# A multi-arch flake whose non-host hashes cannot be resolved from a build
# must not be left rewritten with fake hashes for the next commit to catch.
# The test gives a temp global an older firecrawl (1.30.0), a fake nix that
# reports a successful build without filling anything, and the recorded
# fixtures (latest 1.31.0). The updater must restore 1.30.0, leave no fake
# hash, write a HOLD, and report the revert.
#
# Usage: tests/update/auto-hold.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/global/devbox.d" "$WORK/global/bin" "$WORK/bin"
printf '#!/bin/sh\nexit 0\n' > "$WORK/global/bin/post-install"
chmod +x "$WORK/global/bin/post-install"
cp -r "$REPO/devbox.d/firecrawl" "$WORK/global/devbox.d/firecrawl"
sed -i -E 's/version = "1\.[0-9]+\.[0-9]+"/version = "1.30.0"/' "$WORK/global/devbox.d/firecrawl/flake.nix"
rm -f "$WORK/global/devbox.d/firecrawl/HOLD"
if grep -qF 'sha256-AAAA' "$WORK/global/devbox.d/firecrawl/flake.nix"; then
    echo "FAIL: the fixture flake already has a fake hash"
    exit 1
fi
printf '{"packages":{"path:devbox.d/firecrawl":{}}}\n' > "$WORK/global/devbox.json"
printf 'firecrawl\n' > "$WORK/enabled.txt"
cat > "$WORK/bin/nix" <<'SH'
#!/bin/sh
exit 0
SH
chmod +x "$WORK/bin/nix"

if UPDATE_FLAKE_FIXTURES="$REPO/tests/detection/fixtures" \
   UPDATE_FLAKE_TEST_ROOT="$WORK/global" \
   UPDATE_FLAKE_ENABLED="$WORK/enabled.txt" \
   PATH="$WORK/bin:$REPO/tests/detection/fakebin:$PATH" \
   bash "$REPO/bin/update-flake" -a >"$WORK/out.txt" 2>&1; then
    :
else
    echo "FAIL: update-flake exited non-zero"
    cat "$WORK/out.txt" >&2
    exit 1
fi

if ! grep -q "reverted and held: unresolved hashes" "$WORK/out.txt"; then
    echo "FAIL: the revert was not reported"
    cat "$WORK/out.txt" >&2
    exit 1
fi
if ! grep -q 'version = "1.30.0"' "$WORK/global/devbox.d/firecrawl/flake.nix"; then
    echo "FAIL: the flake was not restored to its previous version"
    grep -n 'version =' "$WORK/global/devbox.d/firecrawl/flake.nix" >&2
    exit 1
fi
if grep -qF 'sha256-AAAA' "$WORK/global/devbox.d/firecrawl/flake.nix"; then
    echo "FAIL: a fake hash survived the revert"
    grep -n 'sha256-AAAA' "$WORK/global/devbox.d/firecrawl/flake.nix" >&2
    exit 1
fi
if [ ! -f "$WORK/global/devbox.d/firecrawl/HOLD" ]; then
    echo "FAIL: no HOLD was written"
    exit 1
fi

printf 'all auto-hold tests passed\n'
