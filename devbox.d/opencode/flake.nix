# OpenCode dev CLI, packaged from the upstream dev desktop DEB.
#
# Why the desktop DEB: upstream publishes no standalone CLI binary for the
# amd64 line; the dev desktop DEB bundles the real CLI at
# usr/share/opencode-dev/opencode-cli, which is extracted here. The full
# Electron desktop app (opt/OpenCode Dev/ai.opencode.desktop.dev) is not packaged.
#
# Bump: re-fetch https://opencode.ai/update/api/dev/desktop/opencode/,
# take `.version` and `metadata.targets["linux-x64-deb"]` (url, sha256),
# convert the hex sha256 to SRI (sha256-<base64 of the raw digest>), and
# update the literal `version` and `srcHash` declared below. The URL
# embeds ${version} under files/bin/.
{
  description = "OpenCode dev desktop build - AI coding agent TUI (prebuilt deb CLI)";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      supportedSystems = [ "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;

      # Keep this literal so repo detectors can parse it.
      version = "0.0.0-dev-1461";

      # Literal SRI hash, declared OUTSIDE the pkgs scope so
      # pkgs.lib.fakeHash does not evaluate here and a bump can reset it.
      srcHash = "sha256-5OmUdmyF8rGnpEvVO0ShQ8aZgGXyhrVZbBhC1Dx9nuo=";
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        rec {
          opencode = pkgs.stdenv.mkDerivation {
            pname = "opencode";
            inherit version;

            src = pkgs.fetchurl {
              url = "https://opencode.ai/files/bin/${version}/opencode-desktop-linux-amd64.deb";
              hash = srcHash;
            };

            dontUnpack = true;
            dontStrip = true;

            nativeBuildInputs = with pkgs; [
              autoPatchelfHook
              xz
              zstd
            ];

            installPhase = ''
              runHook preInstall

              ar vx "$src"
              # The data payload may be xz or zstd, so accept either
              # instead of pinning the compression.
              if [ -e data.tar.zst ]; then
                unzstd -q -f data.tar.zst -o data.tar
              else
                mv data.tar.xz data.tar
              fi
              tar -xf data.tar

              install -D -m755 usr/share/opencode-dev/opencode-cli $out/bin/opencode
              install -D -m644 usr/share/opencode-dev/opencode-cli.version $out/share/opencode/opencode-cli.version

              runHook postInstall
            '';

            doInstallCheck = true;
            installCheckPhase = ''
              runHook preInstallCheck
              export HOME="$TMPDIR"
              $out/bin/opencode --version | grep -q "${version}"
              runHook postInstallCheck
            '';

            meta = with pkgs.lib; {
              description = "OpenCode dev desktop build - AI coding agent TUI (prebuilt deb CLI)";
              homepage = "https://opencode.ai/v2/docs";
              license = licenses.mit;
              mainProgram = "opencode";
              # Lower than the default priority (5), so this deb CLI wins
              # bin/opencode collisions in nix profile / buildEnv-style
              # managers, protecting it if a future native tarball
              # reintroduces bin/opencode.
              priority = 1;
              platforms = supportedSystems;
            };
          };

          default = opencode;
        }
      );

      apps = forAllSystems (system: {
        opencode = {
          type = "app";
          program = "${self.packages.${system}.opencode}/bin/opencode";
        };
        default = self.apps.${system}.opencode;
      });
    };
}
