# OpenCode Rune — the Rust/Rune native desktop client for OpenCode, packaged
# from its prebuilt dev-channel DEB.
#
# Why the DEB and not the AppImage/RPM: the AppImage is the same payload plus
# a squashfs and a bundled glibc (worse on NixOS), and the RPM adds nothing.
# The DEB carries a single stripped 158 MB binary plus a tiny declared
# dependency set and no bundled libraries, so it is extracted directly.
#
# The upstream URL embeds the file's sha256 as a path segment (the
# 42008435… hex below IS the sha256 of the file, also recorded as the SRI
# srcHash). The dev channel publishes no versioned URLs, so a bump means
# re-prefetching the …/dev/linux-x64.deb URL and pasting the new hash and
# version. An arm64 DEB is published too (same URL pattern with
# linux-arm64.deb); its hash is not yet recorded here.
{
  description = "opencode-rune - OpenCode (Rune) native desktop client";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      supportedSystems = [ "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;

      # The deb control Version is 0.0.0~dev.600; keep this literal so
      # bin/update-flake can parse it.
      version = "0.0.0-dev-600";

      # Literal SRI hash, declared OUTSIDE the pkgs scope so
      # pkgs.lib.fakeHash does not evaluate here and a bump can reset it.
      srcHash = "sha256-QgCENVzhkPumjEf2X3ZjZSgYAac6I+XE4hbhSWTodS0=";
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        rec {
          opencode-rune = pkgs.stdenv.mkDerivation rec {
            pname = "opencode-rune";
            inherit version;

            src = pkgs.fetchurl {
              url = "https://anoma.ly/release/opencode/files/420084355ce190fba68c47f65f766365281801a73a23e5c4e216e14964e8752d/OpenCode-Rune-${version}-linux-x64.deb";
              hash = srcHash;
            };

            dontUnpack = true;
            dontStrip = true;

            # The payload's ELF interpreter is /lib64/ld-linux-x86-64.so.2, which
            # on NixOS is nix-ld and hands the binary the SYSTEM glibc. The hook
            # points the interpreter at the store's glibc and fills the RPATH
            # with the libraries below.
            nativeBuildInputs = with pkgs; [
              autoPatchelfHook
              makeWrapper
              zstd
            ];

            # DT_NEEDED on the binary is only libgcc_s, libm, libc, ld-linux;
            # everything else (X11, Wayland, Vulkan, fontconfig, ALSA,
            # xkbcommon) is dlopened at runtime, so autoPatchelfHook alone is
            # not enough — the wrapper below prepends these to LD_LIBRARY_PATH.
            runtimeLibs = with pkgs; [
              alsa-lib
              fontconfig
              freetype
              libx11
              libxcb
              libxkbcommon
              libxi
              libxcursor
              libxrandr
              wayland
              vulkan-loader
              libglvnd
              dbus
              libgcc.lib
            ];

            buildInputs = runtimeLibs;

            installPhase = ''
              runHook preInstall

              # The store path is read-only, so the in-app self-updater will
              # fail; bump by rebuilding this flake instead.
              ar vx "$src"
              # The data payload is zstd up to dev-566 and xz from dev-600 on,
              # so accept either instead of pinning the compression.
              if [ -e data.tar.zst ]; then
                unzstd -q -f data.tar.zst -o data.tar
              else
                mv data.tar.xz data.tar
              fi
              tar -xf data.tar

              # Keep $out/bin/opencode-rune and $out/share/… so the
              # ../share/opencode-rune/opencode-cli relationship the app may
              # resolve relative to its own exe path survives the wrapper.
              # The real binary sits at .opencode-rune-wrapped; the wrapper
              # shell script goes to opencode-rune.
              install -D -m755 usr/bin/opencode-rune $out/bin/.opencode-rune-wrapped

              mkdir -p $out/share/opencode-rune
              install -m755 usr/share/opencode-rune/opencode-cli $out/share/opencode-rune/opencode-cli
              install -m644 usr/share/opencode-rune/opencode-cli.version $out/share/opencode-rune/opencode-cli.version
              install -m644 usr/share/opencode-rune/apparmor-profile $out/share/opencode-rune/apparmor-profile

              # The CLI is a separate binary; putting it on PATH is harmless.
              ln -s ../share/opencode-rune/opencode-cli $out/bin/opencode-cli

              for size in 16 22 24 32 48 64 128 256 512; do
                install -D -m644 usr/share/icons/hicolor/''${size}x''${size}/apps/opencode-rune.png \
                  $out/share/icons/hicolor/''${size}x''${size}/apps/opencode-rune.png
              done

              install -D -m644 usr/share/doc/opencode-rune/LICENSE \
                $out/share/licenses/opencode-rune/LICENSE
              install -D -m644 usr/share/doc/opencode-rune/THIRD_PARTY_NOTICES.md \
                $out/share/licenses/opencode-rune/THIRD_PARTY_NOTICES.md

              # Desktop entry written via heredoc (house style).
              install -D -m644 /dev/stdin $out/share/applications/opencode-rune.desktop <<EOF
              [Desktop Entry]
              Type=Application
              Name=OpenCode (Rune)
              Comment=OpenCode (Rune) native desktop client
              Exec=$out/bin/opencode-rune %u
              Icon=opencode-rune
              Terminal=false
              Categories=Development;
              MimeType=x-scheme-handler/opencode-rune;
              StartupWMClass=opencode-rune
              EOF

              # Vulkan/GPU drivers are not hardcoded; the host's
              # hardware.graphics path is picked up via LD_LIBRARY_PATH at
              # runtime.
              makeWrapper $out/bin/.opencode-rune-wrapped $out/bin/opencode-rune \
                --prefix LD_LIBRARY_PATH : "${pkgs.lib.makeLibraryPath runtimeLibs}"

              runHook postInstall
            '';

            meta = with pkgs.lib; {
              description = "OpenCode (Rune) native desktop client";
              homepage = "https://opencode.ai";
              license = licenses.mit;
              mainProgram = "opencode-rune";
              platforms = supportedSystems;
            };
          };

          default = opencode-rune;
        }
      );

      apps = forAllSystems (system: {
        opencode-rune = {
          type = "app";
          program = "${self.packages.${system}.opencode-rune}/bin/opencode-rune";
        };
        default = self.apps.${system}.opencode-rune;
      });
    };
}
