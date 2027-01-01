#!/usr/bin/env bash
# Test the hash resolution of bin/update-flake.
#
# A flake can carry several hash attributes: the source hash of the package
# and the hash of a dependency built from the same source tree. The build
# error names the fake hash it rejected, so the real hash must go back into
# THAT attribute. When every attribute shared one fake, the paste-back could
# only guess and wrote a dependency's hash into the source attribute - the
# flake then built the wrong thing under the right name.
#
# The test runs the updater against a synthetic flake with two hash
# attributes and a fake `nix` that reports a hash mismatch for one of them.
#
# Usage: tests/update/hash-resolution.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
FIXTURES="$HERE/../detection/fixtures"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/update-flake-hashes.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

GLOBAL="$WORK/global"
FLAKE="$GLOBAL/devbox.d/whichllm"
mkdir -p "$FLAKE" "$WORK/bin"

cat > "$GLOBAL/devbox.json" <<'JSON'
{
  "packages": {
    "path:devbox.d/whichllm": {}
  }
}
JSON

# Two hash attributes: the source hash of the package and the hash of a
# dependency built from the same tree. The source hash comes first in the
# file, the dependency's hash second.
cat > "$FLAKE/flake.nix" <<'NIX'
{
  description = "whichllm - two hash attributes";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  outputs = { self, nixpkgs }:
    let
      version = "0.5.20";
      srcHash = "sha256-wipPzJzxsHc3P/ZDjEWe7yXcVBZ9zrTc3yKlDwbAlRk=";
    in {
      packages = forAllSystems (pkgs: rec {
        whichllm = pkgs.python3Packages.buildPythonApplication rec {
          pname = "whichllm";
          inherit version;
          src = pkgs.fetchFromGitHub {
            owner = "Andyyyy64";
            repo = "whichllm";
            rev = "v${version}";
            hash = srcHash;
          };
          dependencies = [
            (pkgs.python3Packages.buildPythonPackage rec {
              pname = "dbgpu";
              version = "2025.12";
              hash = "sha256-1KL9w2/1/yrzfo/Yo+B0CrKvc8xeD9oZn9/z1vFob04=";
            })
          ];
        };
        default = whichllm;
      });
    };
}
NIX

# The fake nix: report a hash mismatch for the fake hash that is still in the
# file, naming it as the "specified" value the way nix does. The "got" value
# carries the same discriminator, so the test can tell which attribute got
# which hash.
cat > "$WORK/bin/nix" <<'NIX'
#!/usr/bin/env bash
set -uo pipefail
flake="flake.nix"
[[ -f "$flake" ]] || flake="devbox.d/whichllm/flake.nix"
fake="$(grep -oE 'sha256-AAAA[A-Za-z0-9+/=]*' "$flake" | tail -1)"
[[ -n "$fake" ]] || exit 0
disc="${fake:11:1}"   # "sha256-AAAA" is 11 characters
cat <<EOF
error: hash mismatch in fixed-output derivation '/nix/store/xxx-source.drv':
         specified: $fake
            got:    sha256-GOT${disc}AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
error: Cannot build '/nix/store/xxx-source.drv'.
EOF
exit 1
NIX
chmod +x "$WORK/bin/nix"

export UPDATE_FLAKE_FIXTURES="$FIXTURES"
export UPDATE_FLAKE_TEST_ROOT="$GLOBAL"
export UPDATE_FLAKE_ENABLED="$WORK/enabled.txt"
echo "whichllm" > "$WORK/enabled.txt"
export PATH="$WORK/bin:$HERE/../detection/fakebin:$PATH"

bash "$REPO/bin/update-flake" whichllm > "$WORK/output.txt" 2>&1 || true

failures=0
check() {
    local what="$1" pattern="$2"
    if grep -qE "$pattern" "$FLAKE/flake.nix"; then
        echo "ok   $what"
    else
        echo "FAIL $what: no line matches $pattern"
        sed 's/^/     /' "$FLAKE/flake.nix"
        failures=$((failures + 1))
    fi
}

# The version the updater must land on is the newest release in the fixture,
# not a literal: refreshing the fixture would otherwise rot this assertion.
NEWEST="$(python3 - "$FIXTURES/Andyyyy64__whichllm.json" <<'PY'
import json, re, sys

versions = [
    tuple(int(p) for p in m.groups())
    for m in (re.match(r"v(\d+)\.(\d+)\.(\d+)$", tag)
              for tag in json.load(open(sys.argv[1]))["tags"])
    if m
]
print(".".join(map(str, max(versions))))
PY
)"

# The source hash was the first fake (discriminator A), the dependency's the
# second (discriminator B). Each must come back with ITS OWN discriminator:
# the paste-back that writes the first fake in the file would put the
# dependency's hash into the source attribute.
check "the source hash kept its own value" 'srcHash = "sha256-GOT[A].*";'
check "the dependency hash kept its own value" 'hash = "sha256-GOTB.*";'

# The version bump and the audit comment must survive the resolution.
check "the version was bumped" "version = \"$NEWEST\";"

if grep -qE 'sha256-AAAA' "$FLAKE/flake.nix"; then
    echo "FAIL a fake hash is still in the file"
    failures=$((failures + 1))
else
    echo "ok   no fake hash is left"
fi

if [[ $failures -gt 0 ]]; then
    echo
    echo "$failures check(s) failed"
    echo "--- updater output ---"
    sed 's/^/  /' "$WORK/output.txt"
    echo "--- flake ---"
    sed 's/^/  /' "$FLAKE/flake.nix"
    exit 1
fi
echo
# Second scenario: a multi-arch asset flake filled from release digests.
# The fake gh serves the detection fixtures as usual, but answers the
# release-by-tag call the updater makes for asset digests with assets
# carrying digest fields, and the fake nix converts hex to SRI. Both
# architectures must be filled from the digests, with no fake hash and
# no HOLD written.
GLOBAL2="$WORK/global2"
FLAKE2="$GLOBAL2/devbox.d/multiarch"
FIX2="$WORK/fixtures2"
BIN2="$WORK/bin2"
mkdir -p "$FLAKE2" "$FIX2" "$BIN2" "$GLOBAL2/bin"
printf '#!/bin/sh\nexit 0\n' > "$GLOBAL2/bin/post-install"
chmod +x "$GLOBAL2/bin/post-install"
cat > "$GLOBAL2/devbox.json" <<'JSON'
{"packages":{"path:devbox.d/multiarch":{}}}
JSON
echo "multiarch" > "$WORK/enabled2.txt"

cat > "$FLAKE2/flake.nix" <<'NIX'
{
  description = "multiarch - synthetic asset flake";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  outputs = { self, nixpkgs }:
    let
      supportedSystems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs supportedSystems (system: f nixpkgs.legacyPackages.${system});
      version = "1.0.0";
      systemToTarget = {
        "x86_64-linux" = "multiarch-${version}-linux-x64.tar.gz";
        "aarch64-linux" = "multiarch-${version}-linux-arm64.tar.gz";
      };
      perArchSha256 = {
        x86_64-linux = "sha256-wipPzJzxsHc3P/ZDjEWe7yXcVBZ9zrTc3yKlDwbAlRk=";
        aarch64-linux = "sha256-1KL9w2/1/yrzfo/Yo+B0CrKvc8xeD9oZn9/z1vFob04=";
      };
    in {
      packages = forAllSystems (pkgs: rec {
        multiarch = pkgs.stdenv.mkDerivation {
          pname = "multiarch";
          inherit version;
          src = pkgs.fetchurl {
            url = "https://github.com/fakeowner/multiarch/releases/download/v${version}/${systemToTarget.${pkgs.stdenv.hostPlatform.system}}";
            hash = perArchSha256.${pkgs.stdenv.hostPlatform.system};
          };
          dontUnpack = true;
          installPhase = ''
            mkdir -p $out/bin
          '';
        };
        default = multiarch;
      });
    };
}
NIX

cat > "$FIX2/fakeowner__multiarch.json" <<'JSON'
{
  "repo": "fakeowner/multiarch",
  "default_branch": "main",
  "tags": ["v1.1.0", "v1.0.0"],
  "releases": [
    {
      "tag_name": "v1.1.0",
      "prerelease": false,
      "draft": false,
      "published_at": "2026-02-01T00:00:00Z",
      "assets": [
        {"name": "multiarch-1.1.0-linux-x64.tar.gz", "browser_download_url": "https://github.com/fakeowner/multiarch/releases/download/v1.1.0/multiarch-1.1.0-linux-x64.tar.gz"},
        {"name": "multiarch-1.1.0-linux-x64.tar.gz.sha256", "browser_download_url": "https://github.com/fakeowner/multiarch/releases/download/v1.1.0/multiarch-1.1.0-linux-x64.tar.gz.sha256"},
        {"name": "multiarch-1.1.0-linux-arm64.tar.gz", "browser_download_url": "https://github.com/fakeowner/multiarch/releases/download/v1.1.0/multiarch-1.1.0-linux-arm64.tar.gz"},
        {"name": "multiarch-1.1.0-linux-arm64.tar.gz.sha256", "browser_download_url": "https://github.com/fakeowner/multiarch/releases/download/v1.1.0/multiarch-1.1.0-linux-arm64.tar.gz.sha256"}
      ]
    },
    {
      "tag_name": "v1.0.0",
      "prerelease": false,
      "draft": false,
      "published_at": "2026-01-01T00:00:00Z",
      "assets": []
    }
  ]
}
JSON

X64_HEX="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
ARM_HEX="fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"
EXPECTED_X64="$(python3 -c 'import base64,sys; print("sha256-"+base64.b64encode(bytes.fromhex(sys.argv[1])).decode())' "$X64_HEX")"
EXPECTED_ARM="$(python3 -c 'import base64,sys; print("sha256-"+base64.b64encode(bytes.fromhex(sys.argv[1])).decode())' "$ARM_HEX")"
cat > "$WORK/tag.json" <<JSON
{"tag_name":"v1.1.0","assets":[{"name":"multiarch-1.1.0-linux-x64.tar.gz","digest":"sha256:$X64_HEX","browser_download_url":"https://github.com/fakeowner/multiarch/releases/download/v1.1.0/multiarch-1.1.0-linux-x64.tar.gz"},{"name":"multiarch-1.1.0-linux-x64.tar.gz.sha256","digest":"sha256:$ARM_HEX","browser_download_url":"https://github.com/fakeowner/multiarch/releases/download/v1.1.0/multiarch-1.1.0-linux-x64.tar.gz.sha256"},{"name":"multiarch-1.1.0-linux-arm64.tar.gz","digest":"sha256:$ARM_HEX","browser_download_url":"https://github.com/fakeowner/multiarch/releases/download/v1.1.0/multiarch-1.1.0-linux-arm64.tar.gz"},{"name":"multiarch-1.1.0-linux-arm64.tar.gz.sha256","digest":"sha256:$X64_HEX","browser_download_url":"https://github.com/fakeowner/multiarch/releases/download/v1.1.0/multiarch-1.1.0-linux-arm64.tar.gz.sha256"}]}
JSON

cat > "$BIN2/gh" <<'SH'
#!/usr/bin/env bash
if [[ "$*" == "api repos/fakeowner/multiarch/releases/tags/v1.1.0" ]]; then
  cat "$TAG_JSON"
  exit 0
fi
exec "$DETECTION_FAKE_GH" "$@"
SH
chmod +x "$BIN2/gh"

cat > "$BIN2/nix" <<'PYEOF'
#!/usr/bin/env python3
import base64, sys
args = sys.argv[1:]
if args[:3] == ["hash", "to-sri", "--type"]:
    print("sha256-" + base64.b64encode(bytes.fromhex(args[-1])).decode())
sys.exit(0)
PYEOF
chmod +x "$BIN2/nix"

export TAG_JSON="$WORK/tag.json"
export DETECTION_FAKE_GH="$REPO/tests/detection/fakebin/gh"
UPDATE_FLAKE_FIXTURES="$FIX2" UPDATE_FLAKE_TEST_ROOT="$GLOBAL2" UPDATE_FLAKE_ENABLED="$WORK/enabled2.txt" PATH="$BIN2:$REPO/tests/detection/fakebin:$PATH" bash "$REPO/bin/update-flake" multiarch > "$WORK/output2.txt" 2>&1 || true

check_asset() {
    local what="$1" fixed="$2"
    if grep -qF "$fixed" "$FLAKE2/flake.nix"; then
        echo "ok   $what"
    else
        echo "FAIL $what: no line contains $fixed"
        failures=$((failures + 1))
    fi
}
check_asset "the x86_64 hash came from the linux-x64 digest" "x86_64-linux = \"$EXPECTED_X64\""
check_asset "the aarch64 hash came from the linux-arm64 digest" "aarch64-linux = \"$EXPECTED_ARM\""
check_asset "the asset version was bumped" "version = \"1.1.0\""
if grep -qF 'sha256-AAAA' "$FLAKE2/flake.nix"; then
    echo "FAIL a fake hash is still in the asset flake"
    failures=$((failures + 1))
else
    echo "ok   no fake hash is left in the asset flake"
fi
if [[ -f "$FLAKE2/HOLD" ]]; then
    echo "FAIL a HOLD was written for the asset flake"
    failures=$((failures + 1))
else
    echo "ok   no HOLD was written for the asset flake"
fi
if [[ $failures -gt 0 ]]; then
    echo
    echo "$failures asset-digest check(s) failed"
    echo "--- updater output (asset scenario) ---"
    sed 's/^/  /' "$WORK/output2.txt"
    echo "--- flake (asset scenario) ---"
    sed 's/^/  /' "$FLAKE2/flake.nix"
    exit 1
fi

# Third scenario: a short architecture target that appears in several assets.
# The flake URL selects Ambig-linux-<arch>.tar.gz, while the release also has a
# raw binary and a macOS zip carrying the same arch token. The digest matcher
# must use the flake URL template to pick the tarball, not fail on ambiguity.
GLOBAL3="$WORK/global3"
FLAKE3="$GLOBAL3/devbox.d/ambigarch"
FIX3="$WORK/fixtures3"
BIN3="$WORK/bin3"
mkdir -p "$FLAKE3" "$FIX3" "$BIN3" "$GLOBAL3/bin"
printf '#!/bin/sh\nexit 0\n' > "$GLOBAL3/bin/post-install"
chmod +x "$GLOBAL3/bin/post-install"
cat > "$GLOBAL3/devbox.json" <<'JSON'
{"packages":{"path:devbox.d/ambigarch":{}}}
JSON
echo "ambigarch" > "$WORK/enabled3.txt"

cat > "$FLAKE3/flake.nix" <<'NIX'
{
  description = "ambigarch - short architecture target";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  outputs = { self, nixpkgs }:
    let
      supportedSystems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs supportedSystems (system: f nixpkgs.legacyPackages.${system});
      version = "0.4.83";
      systemToTarget = {
        "x86_64-linux" = "x86_64";
        "aarch64-linux" = "aarch64";
      };
      systemToHash = {
        "x86_64-linux" = "sha256-oldX86AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
        "aarch64-linux" = "sha256-oldARAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
      };
    in {
      packages = forAllSystems (pkgs: {
        ambigarch = pkgs.stdenv.mkDerivation {
          pname = "ambigarch";
          inherit version;
          src = pkgs.fetchurl {
            url = "https://github.com/fakeowner/ambigarch/releases/download/v${version}/Ambig-linux-${
              systemToTarget.${pkgs.stdenv.hostPlatform.system}
            }.tar.gz";
            hash = systemToHash.${pkgs.stdenv.hostPlatform.system};
          };
          dontUnpack = true;
          installPhase = ''
            mkdir -p $out/bin
          '';
        };
        default = ambigarch;
      });
    };
}
NIX

cat > "$FIX3/fakeowner__ambigarch.json" <<'JSON'
{
  "repo": "fakeowner/ambigarch",
  "default_branch": "main",
  "tags": ["v0.4.84", "v0.4.83"],
  "releases": [
    {"tag_name": "v0.4.84", "prerelease": false, "draft": false, "published_at": "2026-02-01T00:00:00Z", "assets": [
      {"name": "Ambig-linux-x86_64.tar.gz", "browser_download_url": "https://github.com/fakeowner/ambigarch/releases/download/v0.4.84/Ambig-linux-x86_64.tar.gz"},
      {"name": "Ambig-linux-aarch64.tar.gz", "browser_download_url": "https://github.com/fakeowner/ambigarch/releases/download/v0.4.84/Ambig-linux-aarch64.tar.gz"}
    ]},
    {"tag_name": "v0.4.83", "prerelease": false, "draft": false, "published_at": "2026-01-01T00:00:00Z", "assets": []}
  ]
}
JSON

cat > "$WORK/tag3.json" <<JSON
{"tag_name":"v0.4.84","assets":[
  {"name":"ambig-linux-x86_64","digest":"sha256:$ARM_HEX"},
  {"name":"Ambig-linux-x86_64.tar.gz","digest":"sha256:$X64_HEX"},
  {"name":"Ambig-linux-x86_64.tar.gz.sha256","digest":"sha256:$ARM_HEX"},
  {"name":"Ambig-macOS-x86_64.zip","digest":"sha256:$ARM_HEX"},
  {"name":"ambig-linux-aarch64","digest":"sha256:$X64_HEX"},
  {"name":"Ambig-linux-aarch64.tar.gz","digest":"sha256:$ARM_HEX"},
  {"name":"Ambig-macOS-arm64.zip","digest":"sha256:$X64_HEX"}
]}
JSON

cat > "$BIN3/gh" <<'SH'
#!/usr/bin/env bash
if [[ "$*" == "api repos/fakeowner/ambigarch/releases/tags/v0.4.84" ]]; then
  cat "$TAG3_JSON"
  exit 0
fi
exec "$DETECTION_FAKE_GH" "$@"
SH
chmod +x "$BIN3/gh"
cp "$BIN2/nix" "$BIN3/nix"

export TAG3_JSON="$WORK/tag3.json"
UPDATE_FLAKE_FIXTURES="$FIX3" UPDATE_FLAKE_TEST_ROOT="$GLOBAL3" UPDATE_FLAKE_ENABLED="$WORK/enabled3.txt" PATH="$BIN3:$REPO/tests/detection/fakebin:$PATH" bash "$REPO/bin/update-flake" ambigarch > "$WORK/output3.txt" 2>&1 || true

if grep -qF "\"x86_64-linux\" = \"$EXPECTED_X64\"" "$FLAKE3/flake.nix"; then
    echo "ok   the short x86_64 target picked the URL's tarball digest"
else
    echo "FAIL the short x86_64 target picked the URL's tarball digest"
    failures=$((failures + 1))
fi
if grep -qF "\"aarch64-linux\" = \"$EXPECTED_ARM\"" "$FLAKE3/flake.nix"; then
    echo "ok   the short aarch64 target picked the URL's tarball digest"
else
    echo "FAIL the short aarch64 target picked the URL's tarball digest"
    failures=$((failures + 1))
fi
if grep -qF 'version = "0.4.84"' "$FLAKE3/flake.nix" && ! grep -qF 'sha256-AAAA' "$FLAKE3/flake.nix"; then
    echo "ok   the ambiguous asset flake was bumped without fake hashes"
else
    echo "FAIL the ambiguous asset flake was bumped without fake hashes"
    failures=$((failures + 1))
fi
if [[ ! -f "$FLAKE3/HOLD" ]]; then
    echo "ok   no HOLD was written for the ambiguous asset flake"
else
    echo "FAIL a HOLD was written for the ambiguous asset flake"
    failures=$((failures + 1))
fi
if [[ $failures -gt 0 ]]; then
    echo
    echo "$failures asset-digest check(s) failed"
    echo "--- updater output (ambiguous asset scenario) ---"
    sed 's/^/  /' "$WORK/output3.txt"
    echo "--- flake (ambiguous asset scenario) ---"
    sed 's/^/  /' "$FLAKE3/flake.nix"
    exit 1
fi

echo "OK: every hash goes back into the attribute it belongs to"
