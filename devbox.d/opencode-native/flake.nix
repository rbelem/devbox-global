# opencode-native — the prebuilt Rust CLI from anomalyco/opencode's cli-rs
# prerelease line, packaged from the upstream release tarball.
#
# Not to be confused with:
#   - v2.5.1 desktop (.deb/AppImage) and bun CLI tarballs in the latest
#     overall GitHub release;
#   - devbox.d/opencode, the source build on our own bun;
#   - devbox.d/opencode-rune, the Rune DESKTOP client from a .deb.
#
# The tarball ships TWO distinct ELF binaries side by side (not a symlink):
# opencode-native (113 MB stripped PIE, this package at
# 0.1.0-preview.6) and opencode (274 MB, reports v2.5.1), plus
# opencode.version containing "2.5.1" for that sibling. Both are
# dynamically linked only against glibc (libm/libc/libpthread/libdl/
# ld-linux, per readelf -d/ldd), so autoPatchelfHook + stdenv.cc.cc.lib
# suffice and no wrapper is needed (--version/--help run clean).
# The native binary's upgrade/server paths check for opencode and
# opencode.version BESIDE itself ("... is not an opencode-native release
# folder, which has its own opencode and opencode.version beside
# opencode-native"), so all three are installed together in $out/bin and
# the version file is kept verbatim — it describes the sibling, not this
# package, and must not be "fixed" to match the bump below.
#
# Bump: pick the new cli-rs tag, then update version, the tag in the URL,
# and srcHash together. Re-verify srcHash against the release SHA256SUMS
# entry or the gh asset digest for
# opencode-native-<version>-x86_64-unknown-linux-gnu.tar.gz, and re-check
# the tarball layout (ls -l, file/readelf -d, direct --version) before
# trusting the installPhase below.
{
  description = "opencode-native - OpenCode native Rust CLI (prebuilt cli-rs release)";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      supportedSystems = [ "x86_64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs supportedSystems (s: f nixpkgs.legacyPackages.${s});

      # Literal version, declared OUTSIDE the pkgs scope so
      # bin/update-flake can parse it and pkgs.lib.fakeHash does not
      # evaluate here.
      version = "0.1.0-preview.6";

      # Literal SRI hash of the tarball below, also declared OUTSIDE the
      # pkgs scope. Verified 2026-12-14 against the gh asset digest and
      # the release SHA256SUMS: hex
      # 342536c0bee0af6d2065b15494c928492b64f1ddd1651f05a58a49e390bd488e.
      srcHash = "sha256-NCU2wL7gr20gZbFUlMkoSStk8d3RZR8FpYpJ45C9SI4=";
    in
    {
      packages = forAllSystems (pkgs: rec {
        opencode-native = pkgs.stdenv.mkDerivation (finalAttrs: {
          pname = "opencode-native";
          inherit version;

          src = pkgs.fetchurl {
            url = "https://github.com/anomalyco/opencode/releases/download/cli-rs-v0.1.0-preview.6/opencode-native-${version}-x86_64-unknown-linux-gnu.tar.gz";
            hash = srcHash;
          };

          sourceRoot = "opencode-native-${version}-x86_64-unknown-linux-gnu";

          nativeBuildInputs = [ pkgs.autoPatchelfHook ];
          # Both binaries need only glibc (see header): libm, libc,
          # libpthread, libdl and ld-linux.
          buildInputs = [ pkgs.stdenv.cc.cc.lib ];

          dontConfigure = true;
          dontBuild = true;

          installPhase = ''
            runHook preInstall
            mkdir -p $out/bin
            # Real sibling binary, not a symlink: opencode is a distinct
            # ELF reporting v2.5.1, and opencode-native looks for it (and
            # opencode.version, kept beside it verbatim) in its own folder.
            install -D -m755 opencode-native $out/bin/opencode-native
            install -D -m755 opencode $out/bin/opencode
            install -D -m644 opencode.version $out/bin/opencode.version
            install -D -m644 LICENSE $out/share/licenses/opencode-native/LICENSE
            runHook postInstall
          '';

          doInstallCheck = true;
          installCheckPhase = ''
            runHook preInstallCheck
            $out/bin/opencode-native --version | grep -q "${finalAttrs.version}"
            runHook postInstallCheck
          '';

          meta = {
            description = "OpenCode native Rust CLI (prebuilt cli-rs prerelease binary; not the devbox.d/opencode source build or the opencode-rune desktop client)";
            homepage = "https://github.com/anomalyco/opencode";
            sourceProvenance = [ pkgs.lib.sourceTypes.binaryNativeCode ];
            license = pkgs.lib.licenses.mit;
            platforms = supportedSystems;
            mainProgram = "opencode-native";
          };
        });

        default = opencode-native;
      });

      apps = forAllSystems (
        pkgs:
        let
          system = pkgs.stdenv.hostPlatform.system;
        in
        {
          opencode-native = {
            type = "app";
            program = "${self.packages.${system}.opencode-native}/bin/opencode-native";
          };
          default = self.apps.${system}.opencode-native;
        }
      );
    };
}
