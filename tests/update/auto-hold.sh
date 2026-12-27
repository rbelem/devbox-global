#!/usr/bin/env bash
# Offline tests for update-flake's auto-hold on flaky updates.
#
# A multi-arch flake whose non-host hashes cannot be resolved from a build
# must not be left rewritten with fake hashes for the next commit to catch.
# The test gives a temp global an older firecrawl (1.30.0), a fake nix that
# reports a successful build without filling anything, and the recorded
# fixtures (latest 1.31.0). The updater must restore 1.30.0, leave no fake
# hash, write a HOLD, and report the revert.
#
# A resolved bump whose final build still fails for a non-hash reason (like
# staying in sync with a package-lock.json) must be reverted and held too.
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

# -- resolved hashes but final build fails: revert and hold ----------------
GLOBAL2="$WORK/global2"
FLAKE2="$GLOBAL2/devbox.d/firecrawl"
BIN2="$WORK/bin2"
mkdir -p "$FLAKE2" "$BIN2" "$GLOBAL2/bin"
printf '#!/bin/sh\nexit 0\n' > "$GLOBAL2/bin/post-install"
chmod +x "$GLOBAL2/bin/post-install"
cp -r "$REPO/devbox.d/firecrawl/." "$FLAKE2/"
sed -i -E 's/version = "1\.[0-9]+\.[0-9]+"/version = "1.30.0"/' "$FLAKE2/flake.nix"
rm -f "$FLAKE2/HOLD"
printf '{"packages":{"path:devbox.d/firecrawl":{}}}\n' > "$GLOBAL2/devbox.json"
printf 'firecrawl\n' > "$WORK/enabled2.txt"
cat > "$BIN2/nix" <<'SH'
#!/usr/bin/env bash
set -uo pipefail
flake="flake.nix"
[[ -f "$flake" ]] || flake="devbox.d/firecrawl/flake.nix"
fake="$(grep -oE 'sha256-AAAA[A-Za-z0-9+/=]*' "$flake" | head -1 || true)"
if [[ -n "$fake" ]]; then
    cat <<EOF
error: hash mismatch in fixed-output derivation '/nix/store/xxx-source.drv':
         specified: $fake
            got:    sha256-RESOLVEDAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
EOF
    exit 1
fi
echo "error: npm ci failed: package-lock.json is out of sync" >&2
exit 1
SH
chmod +x "$BIN2/nix"

if UPDATE_FLAKE_FIXTURES="$REPO/tests/detection/fixtures" \
   UPDATE_FLAKE_TEST_ROOT="$GLOBAL2" \
   UPDATE_FLAKE_ENABLED="$WORK/enabled2.txt" \
   PATH="$BIN2:$REPO/tests/detection/fakebin:$PATH" \
   bash "$REPO/bin/update-flake" -a >"$WORK/out2.txt" 2>&1; then
    :
else
    echo "FAIL: update-flake exited non-zero after holding a failed build"
    cat "$WORK/out2.txt" >&2
    exit 1
fi
if ! grep -q "reverted and held: build check failed" "$WORK/out2.txt"; then
    echo "FAIL: the failed-build revert was not reported"
    cat "$WORK/out2.txt" >&2
    exit 1
fi
if ! grep -q 'version = "1.30.0"' "$FLAKE2/flake.nix"; then
    echo "FAIL: the flake was not restored after the failed build"
    grep -n 'version =' "$FLAKE2/flake.nix" >&2
    exit 1
fi
if grep -qF 'sha256-RESOLVED' "$FLAKE2/flake.nix"; then
    echo "FAIL: the resolved hash survived the revert"
    grep -n 'sha256-' "$FLAKE2/flake.nix" >&2
    exit 1
fi
if [ ! -f "$FLAKE2/HOLD" ] || ! grep -q 'build check failed' "$FLAKE2/HOLD"; then
    echo "FAIL: no build-check HOLD was written"
    cat "$FLAKE2/HOLD" 2>/dev/null >&2
    exit 1
fi

# -- verification timeout: revert and hold with a timeout reason -----------
GLOBAL3="$WORK/global3"
FLAKE3="$GLOBAL3/devbox.d/firecrawl"
BIN3="$WORK/bin3"
mkdir -p "$FLAKE3" "$BIN3" "$GLOBAL3/bin"
printf '#!/bin/sh\nexit 0\n' > "$GLOBAL3/bin/post-install"
chmod +x "$GLOBAL3/bin/post-install"
cp -r "$REPO/devbox.d/firecrawl/." "$FLAKE3/"
sed -i -E 's/version = "1\.[0-9]+\.[0-9]+"/version = "1.30.0"/' "$FLAKE3/flake.nix"
rm -f "$FLAKE3/HOLD"
printf '{"packages":{"path:devbox.d/firecrawl":{}}}\n' > "$GLOBAL3/devbox.json"
printf 'firecrawl\n' > "$WORK/enabled3.txt"
cat > "$BIN3/nix" <<'SH'
#!/usr/bin/env bash
set -uo pipefail
flake="flake.nix"
[[ -f "$flake" ]] || flake="devbox.d/firecrawl/flake.nix"
fake="$(grep -oE 'sha256-AAAA[A-Za-z0-9+/=]*' "$flake" | head -1 || true)"
if [[ -n "$fake" ]]; then
    cat <<EOF
error: hash mismatch in fixed-output derivation '/nix/store/xxx-source.drv':
         specified: $fake
            got:    sha256-TIMEOUTAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
EOF
    exit 1
fi
sleep 5
exit 0
SH
chmod +x "$BIN3/nix"

if UPDATE_FLAKE_FIXTURES="$REPO/tests/detection/fixtures" \
   UPDATE_FLAKE_TEST_ROOT="$GLOBAL3" \
   UPDATE_FLAKE_ENABLED="$WORK/enabled3.txt" \
   UPDATE_FLAKE_BUILD_TIMEOUT=1 \
   PATH="$BIN3:$REPO/tests/detection/fakebin:$PATH" \
   bash "$REPO/bin/update-flake" -a >"$WORK/out3.txt" 2>&1; then
    :
else
    echo "FAIL: update-flake exited non-zero after holding a timed-out build"
    cat "$WORK/out3.txt" >&2
    exit 1
fi
if ! grep -q "build check timed out after 1s" "$WORK/out3.txt" || ! grep -q "reverted and held: build check failed" "$WORK/out3.txt"; then
    echo "FAIL: the timed-out build was not reverted and held"
    cat "$WORK/out3.txt" >&2
    exit 1
fi
if [ ! -f "$FLAKE3/HOLD" ] || ! grep -q 'timed out' "$FLAKE3/HOLD"; then
    echo "FAIL: no timeout HOLD was written"
    cat "$FLAKE3/HOLD" 2>/dev/null >&2
    exit 1
fi

printf 'all auto-hold tests passed\n'
