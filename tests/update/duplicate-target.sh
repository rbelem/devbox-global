#!/usr/bin/env bash
# Offline test for twin rows that share one flake.nix.
#
# devbox.json enables both opencode and opencode#opencode-desktop. The
# detector reports both rows, but one flake.nix carries one version. After
# the first row bumps it, the second row must be recognized as the same
# flake update instead of warning that the old version is missing.
#
# Usage: tests/update/duplicate-target.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

GLOBAL="$WORK/global"
FLAKE="$GLOBAL/devbox.d/opencode"
mkdir -p "$FLAKE" "$GLOBAL/bin" "$WORK/bin"
printf '#!/bin/sh\nexit 0\n' > "$GLOBAL/bin/post-install"
chmod +x "$GLOBAL/bin/post-install"

cp "$REPO/devbox.d/opencode/flake.nix" "$FLAKE/flake.nix"
sed -i -E 's/version = "[0-9]+\.[0-9]+\.[0-9]+"/version = "2.6.6"/' "$FLAKE/flake.nix"
printf '{"packages":{"path:devbox.d/opencode":{},"path:devbox.d/opencode#opencode-desktop":{}}}\n' > "$GLOBAL/devbox.json"
printf 'opencode\nopencode#opencode-desktop\n' > "$WORK/enabled.txt"

# Pin the upstream fixture locally: this test asserts the fixed 2.6.6 → 2.6.7
# bump and must not break whenever the tracked repo fixture moves on.
mkdir -p "$WORK/fixtures"
cat > "$WORK/fixtures/anomalyco__opencode.json" <<'JSON'
{
 "default_branch": "dev",
 "releases": [
  {
   "assets": [
    {
     "browser_download_url": "https://github.com/anomalyco/opencode/releases/download/v2.6.7/opencode-desktop-linux-amd64.deb",
     "name": "opencode-desktop-linux-amd64.deb"
    }
   ],
   "draft": false,
   "prerelease": false,
   "published_at": "2026-12-22T10:06:34Z",
   "tag_name": "v2.6.7"
  },
  {
   "assets": [],
   "draft": false,
   "prerelease": false,
   "published_at": "2026-12-20T07:28:46Z",
   "tag_name": "v2.6.6"
  }
 ],
 "repo": "anomalyco/opencode",
 "tag_dates": {},
 "tags": [
  "v2.6.7",
  "v2.6.6"
 ]
}
JSON

# Resolve the reset srcHash through one deliberate hash-mismatch build.
cat > "$WORK/bin/nix" <<'NIX'
#!/usr/bin/env bash
set -uo pipefail
fake="$(grep -oE 'sha256-AAAA[A-Za-z0-9+/=]*' flake.nix | tail -1)"
[[ -n "$fake" ]] || exit 0
cat <<EOF
error: hash mismatch in fixed-output derivation '/nix/store/xxx-source.drv':
         specified: $fake
            got:    sha256-RESOLVEDAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
error: Cannot build '/nix/store/xxx-source.drv'.
EOF
exit 1
NIX
chmod +x "$WORK/bin/nix"

if UPDATE_FLAKE_FIXTURES="$WORK/fixtures" \
   UPDATE_FLAKE_TEST_ROOT="$GLOBAL" \
   UPDATE_FLAKE_ENABLED="$WORK/enabled.txt" \
   PATH="$WORK/bin:$REPO/tests/detection/fakebin:$PATH" \
   bash "$REPO/bin/update-flake" -a > "$WORK/out.txt" 2>&1; then
    :
else
    echo "FAIL: update-flake exited non-zero"
    cat "$WORK/out.txt" >&2
    exit 1
fi

failures=0
if grep -q "Could not find version" "$WORK/out.txt"; then
    echo "FAIL: the second variant retried the already-updated flake"
    failures=$((failures + 1))
else
    echo "ok   the second variant is skipped as already updated"
fi
if grep -q "already updated to 2.6.7" "$WORK/out.txt"; then
    echo "ok   the skip names the new version"
else
    echo "FAIL: the duplicate skip was not explained"
    failures=$((failures + 1))
fi
if [[ "$(grep -c '2.6.6 → 2.6.7  (anomalyco/opencode)' "$WORK/out.txt")" == "1" ]]; then
    echo "ok   the shared flake was applied once"
else
    echo "FAIL: the shared flake update did not run exactly once"
    failures=$((failures + 1))
fi
if grep -q 'version = "2.6.7"' "$FLAKE/flake.nix" && ! grep -qF 'sha256-AAAA' "$FLAKE/flake.nix"; then
    echo "ok   the shared flake is at the new version with a real hash"
else
    echo "FAIL: the shared flake did not finish at the new version"
    failures=$((failures + 1))
fi
if [[ -f "$FLAKE/HOLD" ]]; then
    echo "FAIL: a HOLD was written for a resolved update"
    failures=$((failures + 1))
else
    echo "ok   no HOLD was written"
fi

if (( failures > 0 )); then
    echo
    sed 's/^/  /' "$WORK/out.txt" >&2
    exit 1
fi
echo "all duplicate-target tests passed"
