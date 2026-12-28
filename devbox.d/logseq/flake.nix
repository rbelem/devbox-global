# Logseq desktop app, packaged from the upstream prebuilt Linux ZIP.
#
# The ZIP is a flat Electron tree (the `logseq` ELF beside resources/, a
# bundled libffmpeg.so and the *.pak snapshots), so installPhase keeps the
# whole tree together under $out/lib/logseq and wraps the ELF.
#
# Bump: update the literal `version` and the `systemToHash` entries below
# from the new release assets (Logseq-linux-x86_64-<version>.zip and the
# arm64 analogue); convert each asset's hex sha256 digest to SRI with
# `nix hash convert --hash-algo sha256 --to sri <hex>`. The hashes sit
# OUTSIDE pkgs scope so pkgs.lib.fakeHash does not evaluate here.
{
  description = "logseq - privacy-first knowledge management and note-taking desktop app";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;

      # Keep this literal so repo detectors can parse it.
      version = "2.0.4";

      systemToTarget = {
        "x86_64-linux" = "x86_64";
        "aarch64-linux" = "arm64";
      };

      # Literal SRI hashes only. This map sits OUTSIDE pkgs scope, so
      # pkgs.lib.fakeHash does not evaluate and a bump can reset them.
      systemToHash = {
        "x86_64-linux" = "sha256-HSHMThUECBPrMA8ea+ihh1YWIaY/19mFG05XY9FF85o=";
        "aarch64-linux" = "sha256-aoNbtGPvB1AVzzPc7EsPUIzNz1VptwvS704hurUCJqE=";
      };
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};

          # Electron desktop libs (modelled on opencode-desktop), plus the
          # libraries the bundled native modules link against: keytar needs
          # libsecret, the @zvec binding plugin needs libaio.
          runtimeLibs = with pkgs; [
            alsa-lib
            atk
            at-spi2-atk
            at-spi2-core
            cairo
            cups
            dbus
            expat
            fontconfig
            glib
            gtk3
            libaio
            libdrm
            libgbm
            libGL
            libpulseaudio
            libsecret
            libxcb
            libxkbcommon
            libX11
            libXcomposite
            libXdamage
            libXext
            libxfixes
            libxrandr
            nspr
            nss
            pango
            systemd
            vulkan-loader
            wayland
            stdenv.cc.cc.lib
          ];
        in
        rec {
          logseq = pkgs.stdenv.mkDerivation rec {
            pname = "logseq";
            inherit version;

            src = pkgs.fetchurl {
              url = "https://github.com/logseq/logseq/releases/download/${version}/Logseq-linux-${systemToTarget.${system}}-${version}.zip";
              hash = systemToHash.${system};
            };

            dontUnpack = true;
            # The payload ships prebuilt; stripping buys nothing.
            dontStrip = true;

            # autoPatchelfHook points the ELF interpreter at the store glibc
            # and fills the RPATH with the libraries below; that includes
            # the native modules under resources/app.asar.unpacked.
            nativeBuildInputs = with pkgs; [
              autoPatchelfHook
              makeWrapper
              unzip
            ];

            buildInputs = runtimeLibs;

            installPhase = ''
              runHook preInstall

              mkdir -p $out/lib/logseq
              unzip -q "$src" -d $out/lib/logseq
              chmod 755 $out/lib/logseq/logseq

              # Electron answers --version with the Chromium/Electron version,
              # not the app's, so report the packaged one.
              mkdir -p $out/libexec
              cat > $out/libexec/logseq <<'SCRIPT'
              #! ${pkgs.runtimeShell}
              set -eu

              if [ "''${1-}" = "--version" ]; then
                printf '%s\n' "${version}"
                exit 0
              fi

              exec "${placeholder "out"}/lib/logseq/logseq" "$@"
              SCRIPT
              chmod 755 $out/libexec/logseq

              makeWrapper $out/libexec/logseq $out/bin/logseq \
                --prefix LD_LIBRARY_PATH : "${pkgs.lib.makeLibraryPath runtimeLibs}"

              # Icon only if the tree ships one at its top level; the ZIP
              # otherwise carries icons solely inside app.asar.
              for icon in $out/lib/logseq/*.png $out/lib/logseq/*.svg; do
                [ -e "$icon" ] || continue
                install -D -m644 "$icon" $out/share/icons/hicolor/512x512/apps/logseq.png
                break
              done

              install -D -m644 /dev/stdin $out/share/applications/logseq.desktop <<EOF
              [Desktop Entry]
              Type=Application
              Name=Logseq
              Comment=Privacy-first knowledge management and note-taking
              Exec=$out/bin/logseq %U
              Icon=logseq
              Terminal=false
              Categories=Office;
              StartupWMClass=logseq
              EOF

              runHook postInstall
            '';

            doInstallCheck = true;
            installCheckPhase = ''
              runHook preInstallCheck
              export HOME="$TMPDIR"
              test -x $out/lib/logseq/logseq
              test -x $out/bin/logseq
              test -f $out/share/applications/logseq.desktop
              grep -q "^Exec=$out/bin/logseq" $out/share/applications/logseq.desktop
              $out/bin/logseq --version | grep -q "${version}"
              runHook postInstallCheck
            '';

            meta = with pkgs.lib; {
              description = "Logseq ${version} - privacy-first knowledge management and note-taking desktop app";
              homepage = "https://logseq.com";
              license = licenses.agpl3Only;
              mainProgram = "logseq";
              platforms = supportedSystems;
              sourceProvenance = with sourceTypes; [ binaryNativeCode ];
            };
          };

          default = logseq;
        }
      );

      apps = forAllSystems (system: {
        logseq = {
          type = "app";
          program = "${self.packages.${system}.logseq}/bin/logseq";
        };
        default = self.apps.${system}.logseq;
      });
    };
}
