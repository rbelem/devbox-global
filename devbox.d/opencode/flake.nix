# OpenCode CLI and desktop app, packaged from the upstream GitHub release desktop DEB.
#
# Why the desktop DEB: upstream publishes no standalone CLI binary for the
# amd64 line; the desktop DEB bundles the real CLI at
# usr/share/opencode/opencode-cli, which is extracted here for the CLI
# package. The desktop ELF is usr/bin/opencode in the DEB
# (opt/OpenCode/ai.opencode is just a symlink to it) and is packaged as
# opencode-desktop, with the bundled CLI installed alongside it.
#
# Bump: take the release asset
# https://github.com/anomalyco/opencode/releases/download/v<version>/opencode-desktop-linux-amd64.deb,
# read its sha256 from the GitHub release asset digest (or the release
# SHA256SUMS), convert the hex digest to SRI (sha256-<base64 of the raw
# digest>), and update the literal `version` and `srcHash` declared below.
{
  description = "OpenCode - AI coding agent TUI and desktop app (prebuilt deb)";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      supportedSystems = [ "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;

      # Keep this literal so repo detectors can parse it.
      version = "2.6.7";

      # Literal SRI hash, declared OUTSIDE the pkgs scope so
      # pkgs.lib.fakeHash does not evaluate here and a bump can reset it.
      srcHash = "sha256-8yjzycZlOgNwX14uuWLpgZgYPzMggWq+EzzZyLlLDQ4=";
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};

          src = pkgs.fetchurl {
            url = "https://github.com/anomalyco/opencode/releases/download/v${version}/opencode-desktop-linux-amd64.deb";
            hash = srcHash;
          };

          desktopLibs = with pkgs; [
            alsa-lib
            fontconfig
            libxkbcommon
            wayland
            libX11
            nss
            nspr
            atk
            at-spi2-atk
            at-spi2-core
            cups
            libdrm
            dbus
            libxcomposite
            libxdamage
            libxfixes
            libxrandr
            libgbm
            pango
            cairo
            libGL
            vulkan-loader
            stdenv.cc.cc.lib
          ];

          desktopLibPath = pkgs.lib.makeLibraryPath desktopLibs;
        in
        rec {
          opencode = pkgs.stdenv.mkDerivation {
            pname = "opencode";
            inherit version src;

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

              install -D -m755 usr/share/opencode/opencode-cli $out/bin/opencode
              install -D -m644 usr/share/opencode/opencode-cli.version $out/share/opencode/opencode-cli.version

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
              description = "OpenCode v${version} - AI coding agent TUI (prebuilt deb CLI)";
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

          opencode-desktop = pkgs.stdenv.mkDerivation {
            pname = "opencode-desktop";
            inherit version src;

            dontUnpack = true;
            dontStrip = true;

            nativeBuildInputs = with pkgs; [
              autoPatchelfHook
              xz
              zstd
              makeWrapper
            ];

            buildInputs = desktopLibs;

            installPhase = ''
              runHook preInstall

              ar vx "$src"
              if [ -e data.tar.zst ]; then
                unzstd -q -f data.tar.zst -o data.tar
              else
                mv data.tar.xz data.tar
              fi
              tar -xf data.tar

              install -D -m755 usr/bin/opencode $out/bin/opencode-desktop-real
              install -D -m755 usr/share/opencode/opencode-cli $out/share/opencode/opencode-cli
              install -D -m644 usr/share/opencode/opencode-cli.version $out/share/opencode/opencode-cli.version
              ln -s ../share/opencode/opencode-cli $out/bin/opencode-cli
              ln -s ../share/opencode/opencode-cli.version $out/bin/opencode-cli.version

              cp -r usr/share/icons $out/share/icons

              install -D -m644 usr/share/applications/ai.opencode.desktop.desktop $out/share/applications/ai.opencode.desktop.desktop
              sed -i -e "s|^Exec=/usr/bin/opencode|Exec=$out/bin/opencode-desktop|" $out/share/applications/ai.opencode.desktop.desktop

              makeWrapper $out/bin/opencode-desktop-real $out/bin/opencode-desktop --prefix LD_LIBRARY_PATH : "${desktopLibPath}"

              runHook postInstall
            '';

            doInstallCheck = true;
            installCheckPhase = ''
              runHook preInstallCheck
              export HOME="$TMPDIR"
              $out/bin/opencode-desktop --version | grep -q "${version}"
              $out/bin/opencode-desktop --list-scenes > /dev/null
              runHook postInstallCheck
            '';

            meta = with pkgs.lib; {
              description = "OpenCode v${version} - desktop app (prebuilt deb)";
              homepage = "https://opencode.ai/v2/docs";
              license = licenses.mit;
              mainProgram = "opencode-desktop";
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
        opencode-desktop = {
          type = "app";
          program = "${self.packages.${system}.opencode-desktop}/bin/opencode-desktop";
        };
        default = self.apps.${system}.opencode;
      });
    };
}
