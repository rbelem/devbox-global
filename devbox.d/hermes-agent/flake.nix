# Hermes Desktop — the native desktop shell for Hermes Agent, packaged from
# the official prebuilt Linux AppImage.
#
# Why the AppImage and not the source build this flake used to carry: upstream
# builds via uv2nix and its nix tree only applies on a pinned patchelf
# 0.19.2 (NixOS/patchelf#672); the branch tip ships 0.15.2, so the source
# build needed a second, older nixpkgs input. The AppImage is the same code
# with the agent runtime (python store, venv, tools) already baked in, and it
# carries its own electron-updater feed — see the installPhase note.
#
# The prebuilt electron dlopens the host's GBM driver from
# /run/opengl-driver/lib/gbm, and a nixpkgs whose glibc is older than the one
# that host mesa was built with cannot load it:
#   MESA-LOADER: failed to open dri: .../libm.so.6:
#     version `GLIBC_2.43' not found (required by .../libgallium-*.so)
# The GPU process then dies and the shell renders in software. Our nixpkgs
# ships a new-enough glibc; keep it that way when bumping the flake.
#
# upstream: NousResearch/hermes-agent
{
  description = "hermes-desktop - native desktop shell for Hermes Agent";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      supportedSystems = [
        "x86_64-linux"
      ];
      forAllSystems =
        f: nixpkgs.lib.genAttrs supportedSystems (system: f nixpkgs.legacyPackages.${system});

      version = "1.0.2";

      # The release directory carries the CI run prefix ("rc.3-", not a
      # pre-release of 1.0.2), so a bump needs that directory confirmed by
      # hand; only the version in the file name is interpolated here.
      systemToUrl = {
        "x86_64-linux" =
          "https://hermes-assets.nousresearch.com/releases/tag/rc.3-v${version}/HermesBundled-${version}-linux-x86_64.AppImage";
      };

      # sha256 of the AppImage. electron-updater's feed publishes a sha512
      # instead; sha256 is the repo convention because bin/update-flake resets
      # and re-resolves sha256 hashes only.
      systemToHash = {
        "x86_64-linux" = "sha256-y1xzvouiAMvO2hHNwwvfY2Rmnf943ZAk7QHeIpzeMCE=";
      };
    in
    {
      packages = forAllSystems (pkgs: rec {
        desktop = pkgs.stdenv.mkDerivation rec {
          pname = "hermes-desktop";
          inherit version;

          src = pkgs.fetchurl {
            url = systemToUrl.${pkgs.stdenv.hostPlatform.system};
            hash = systemToHash.${pkgs.stdenv.hostPlatform.system};
          };

          # The AppImage is an ELF runtime followed by a squashfs image. The
          # payload is extracted and patched (autoPatchelfHook) rather than
          # FUSE-mounted, so the bundled Electron/Chromium and the agent
          # runtime resolve their libraries from /nix/store.
          dontUnpack = true;
          dontStrip = true;

          nativeBuildInputs = [
            pkgs.autoPatchelfHook
            pkgs.binutils
            pkgs.jq
            pkgs.makeWrapper
            pkgs.squashfsTools
          ];

          buildInputs =
            (with pkgs; [
              alsa-lib
              at-spi2-atk
              at-spi2-core
              cairo
              cups
              dbus
              expat
              fontconfig
              freetype
              gdk-pixbuf
              glib
              gsettings-desktop-schemas
              gtk3
              libappindicator-gtk3
              libdrm
              libgbm
              libGL
              libnotify
              libpulseaudio
              libx11
              libxcb
              libxcomposite
              libxdamage
              libxext
              libxfixes
              libxkbcommon
              libxrandr
              nspr
              nss
              pango
              systemd
              vulkan-loader
              wayland
              libxscrnsaver
              libxtst
            ])
            # The bundled agent payload (python store, node, ffmpeg, gh,
            # ripgrep, uv, ...) is a set of prebuilts that link against the
            # usual generic-distro libraries.
            ++ (with pkgs; [
              bzip2
              libffi
              openssl
              sqlite
              util-linux
              xz
              zlib
              stdenv.cc.cc.lib
            ]);

          installPhase = ''
            runHook preInstall

            # unsquashfs wants the payload offset: the end of the ELF
            # runtime, i.e. section table offset + entry size * entry count
            # (the arithmetic nixpkgs' appimageTools uses).
            offset=$(LC_ALL=C readelf -h "$src" |
              awk 'NR==13{e_shoff=$5} NR==18{e_shentsize=$5} NR==19{e_shnum=$5} END{print e_shoff+e_shentsize*e_shnum}')

            appDir=$out/lib/hermes-desktop
            mkdir -p "$appDir"
            unsquashfs -q -o "$offset" -d "$appDir" "$src"

            # The AppImage ships compatibility shims for old distros here:
            # libappindicator3 without the libdbusmenu-gtk3 it needs,
            # libgconf, libindicator3, libXss, libXtst. The store's copies
            # (libappindicator-gtk3, libxscrnsaver, libxtst above)
            # replace them, so the tray never loads a mixed-ABI pair.
            rm -rf "$appDir/usr/lib"

            # electron-updater (6.8.10) would stage a ~1 GB update in the
            # user cache and then rewrite the app directory in place: under
            # /nix/store that write fails (read-only), and a bump belongs in
            # this flake. Point the feed at the local discard port so the
            # check fails before anything is downloaded; the APPIMAGE
            # variable electron-updater requires to install is never set by
            # the wrapper either.
            substituteInPlace "$appDir/resources/app-update.yml" \
              --replace-fail "https://hermes-assets.nousresearch.com/releases/linux/stable/" \
              "http://127.0.0.1:9/"

            # pm.nix_admission.nix_package() reads this stamp to decide the
            # runtime is a Nix install and admits the bundled venv
            # (_sync_nix) instead of rebuilding it from the read-only
            # source: the old "desktop-app" stamp made 'pm install' copy
            # 0444 store files and fail on EACCES, and 'hermes update' falls
            # back to its generic refusal. jq keeps the rest of the stamp
            # (commit, versions, runtime) intact.
            stamp=$appDir/resources/agent-payload/hermes-agent/install-stamp.json
            jq --arg site "$appDir/resources/agent-payload/venv/lib/python3.14/site-packages" \
              '.distribution = "nix" | .pythonPath = [ $site ]' \
              "$stamp" > "$stamp.tmp"
            mv "$stamp.tmp" "$stamp"

            # Electron answers --version with the Chromium/Electron version,
            # not the app's, so report the packaged one.
            mkdir -p $out/libexec
            cat > $out/libexec/hermes-desktop <<'SCRIPT'
            #! ${pkgs.runtimeShell}
            set -eu

            if [ "''${1-}" = "--version" ]; then
              printf '%s\n' "${version}"
              exit 0
            fi

            # Ozone, session-detected, mirroring the app's own
            # linuxOzoneBackend signal: XDG_SESSION_TYPE=wayland, or
            # WAYLAND_DISPLAY set with DISPLAY unset. Prepended, so an
            # explicit --ozone-platform from the caller still wins (later
            # argv entry).
            if [ "''${XDG_SESSION_TYPE-}" = "wayland" ] ||
              { [ -n "''${WAYLAND_DISPLAY-}" ] && [ -z "''${DISPLAY-}" ]; }; then
              set -- --ozone-platform=wayland --enable-features=WaylandWindowDecorations "$@"
            else
              set -- --ozone-platform=x11 "$@"
            fi

            # No sandbox flag at all: with Chromium's default namespace
            # sandbox (unprivileged user namespaces are allowed on this
            # host) the renderer is measured Seccomp:2 / NoNewPrivs:1 and
            # the GPU process maps the host Mesa drivers, hardware GL
            # included. The 'GPU process launch failed: error_code=1002' /
            # 'GPU process isn't usable. Goodbye.' pair logged by
            # content/browser/gpu/gpu_process_host.cc is a GPU child that
            # died before launch, which on Linux spawns through the zygote;
            # here it was the app's own fallback firing (its
            # electron-chunk-main writes <userData>/linux-gpu-fallback.json
            # and relaunches with --disable-gpu), not a sandbox block.
            # chrome-sandbox is never needed: the namespace sandbox is the
            # default.

            # The app's GPU fallback cookie is sticky: linuxGpuChildDeathPath
            # writes <userData>/linux-gpu-fallback.json as {"state":"fallback"}
            # and decideLinuxGpuLaunch honours it until the version changes,
            # so one bad start pins software rendering forever. Delete just
            # that cookie so every launch re-probes.
            gpucookie="''${HERMES_DESKTOP_USER_DATA_DIR:-''${XDG_CONFIG_HOME:-$HOME/.config}/Hermes}/linux-gpu-fallback.json"
            [ -e "$gpucookie" ] && rm -f -- "$gpucookie"

            # Upstream writes package.json into its launch CWD (its
            # packagedWorkingDirectoryTarget is win32-only, so it never
            # chdirs on Linux), so run from a stable state dir instead of
            # whatever directory the caller was in. Path arguments are
            # resolved against the caller's CWD first so relative ones
            # still point at the same files.
            origpwd=$(pwd)
            statedir="''${XDG_STATE_HOME:-$HOME/.local/state}/hermes"
            mkdir -p "$statedir"
            args=()
            for arg in "$@"; do
              case "$arg" in
                -*) args+=("$arg") ;;
                /*) args+=("$arg") ;;
                *)
                  if [ -e "$origpwd/$arg" ]; then
                    args+=("$origpwd/$arg")
                  else
                    args+=("$arg")
                  fi
                  ;;
              esac
            done
            cd "$statedir"

            exec "${placeholder "out"}/lib/hermes-desktop/Hermes Agent" "''${args[@]}"
            SCRIPT
            chmod 755 $out/libexec/hermes-desktop

            # Scrub host python env: an inherited PYTHONPATH from a
            # different python minor (e.g. the devbox profile's
            # python3.14 site-packages) shadows the bundled pydantic_core
            # cpython-312 .so and crashes the backend, which leaves the
            # desktop window with no agent.
            makeWrapper $out/libexec/hermes-desktop $out/bin/hermes-desktop \
              --unset PYTHONPATH \
              --unset PYTHONHOME \
              --unset VIRTUAL_ENV \
              --suffix XDG_DATA_DIRS : "$appDir/usr/share:/usr/share" \
              --set GSETTINGS_SCHEMA_DIR "${pkgs.gsettings-desktop-schemas}/share/glib-2.0/schemas"

            while IFS= read -r -d "" icon; do
              size=$(basename "$(dirname "$(dirname "$icon")")")
              install -Dm644 "$icon" "$out/share/icons/hicolor/$size/apps/hermes-desktop.png"
            done < <(find "$appDir/usr/share/icons" -name '*.png' -print0)

            # A fresh-profile launch reports WM_CLASS
            # "com.nousresearch.hermes-bundled" (upstream's desktopName, not
            # the window title), so match that for icon/taskbar association.
            install -Dm644 /dev/stdin $out/share/applications/hermes-desktop.desktop <<EOF
            [Desktop Entry]
            Type=Application
            Name=Hermes Desktop
            Comment=Native desktop shell for Hermes Agent
            Exec=$out/bin/hermes-desktop %U
            Icon=hermes-desktop
            Terminal=false
            Categories=Development;
            MimeType=x-scheme-handler/hermes;
            StartupWMClass=com.nousresearch.hermes-bundled
            EOF

            runHook postInstall
          '';

          meta = with pkgs.lib; {
            description = "Native desktop shell for Hermes Agent";
            homepage = "https://github.com/NousResearch/hermes-agent";
            # MIT, from the bundle's resources/agent-payload/hermes-agent/LICENSE
            # (upstream's repo reports NOASSERTION; app.asar has no license field).
            license = licenses.mit;
            mainProgram = "hermes-desktop";
            platforms = supportedSystems;
            sourceProvenance = [ sourceTypes.binaryNativeCode ];
          };
        };

        # The AppImage already carries a complete, self-contained agent
        # runtime, so the CLI is a re-exposure of the payload's own wrappers
        # rather than a second package: no source build and no extra download.
        # The payload sits in the desktop output (read-only), and the wrappers
        # resolve their install root by walking their own symlink chain, so
        # they keep working when launched straight out of that path.
        hermes =
          pkgs.runCommand "hermes-${version}"
            {
              nativeBuildInputs = [ pkgs.makeWrapper ];
              meta = {
                description = "CLI for Hermes Agent, from the desktop bundle's agent payload";
                homepage = "https://github.com/NousResearch/hermes-agent";
                license = pkgs.lib.licenses.mit;
                mainProgram = "hermes";
                platforms = supportedSystems;
                sourceProvenance = [ pkgs.lib.sourceTypes.binaryNativeCode ];
              };
            }
            ''
              # Measured, so nothing here has to guess at store writes: the payload
              # wrappers unset PYTHONPATH/PYTHONHOME themselves and skip the
              # venv-sync relaunch (prepare_launch bails out when the install root
              # carries no .git/pyproject.toml), and every writable path they use
              # hangs off HERMES_HOME, whose default 'hermes config path' resolves
              # to $HOME/.hermes/config.yaml:
              #   hermes update                  -> exit 2, "runs from inside the
              #     desktop app bundle", receipt only under
              #     $HERMES_HOME/logs/update_receipts
              #   hermes pm install --tools-only -> exit 0, downloads into
              #     $HERMES_HOME/{installs,tools,cache}
              #   hermes pm install              -> syncs in $HERMES_HOME/cache;
              #     exit 1 with "retry, or run hermes pm doctor" when the
              #     baked read-only uv cache lock defeats it
              # A strace of --version, --help, update and pm status shows no
              # write-mode open, mkdir, rename or unlink under /nix/store, and
              # 'touch .../agent-payload/venv/.probe' answers "Read-only file
              # system". Bytecode is pinned to $PYTHONPYCACHEPREFIX (default
              # ~/.cache/hermes-pycache) by the payload wrapper for the same
              # reason.
              mkdir -p $out/bin
              for f in hermes hermes-agent hermes-acp; do
                makeWrapper ${desktop}/lib/hermes-desktop/resources/agent-payload/bin/$f $out/bin/$f \
                  --unset PYTHONPATH \
                  --unset PYTHONHOME \
                  --unset VIRTUAL_ENV
              done
            '';

        default = hermes;
      });

      apps = forAllSystems (pkgs: {
        desktop = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.desktop}/bin/hermes-desktop";
        };
        default = self.apps.${pkgs.stdenv.hostPlatform.system}.desktop;
      });
    };
}
