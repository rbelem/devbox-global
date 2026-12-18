{
  description = "darkline - Darkline PDF viewer/editor CLI (headless PDF tools)";

  # Darkline is a PDF viewer/editor; this flake ships only its headless
  # `darkline` CLI, not the darkline-desktop app. Upstream distributes
  # prebuilt tarballs via Anomaly's release service and there is no stable
  # GitHub release yet (the stable manifest 404s; the install script falls
  # back to the dev channel), so we pin the dev manifest:
  #   curl -fsSL https://anoma.ly/release/darkline/cli/dev.json | jq
  # Bump procedure: fetch that manifest, then update version, the
  # per-system URLs and the per-system SRI hashes below together (each URL
  # path embeds the manifest sha256hex segment; convert hex to SRI with
  # e.g. `nix hash convert --hash-algo sha256 <hex>` or python
  # hashlib+base64), then rebuild and paste any "got:" hash if needed.
  # Detection note: with no GitHub release line to compare against, the
  # detector reports this flake as unknown/?? -- that is expected,
  # mirroring opencode-browser on the same release service.
  #
  # Platform choice: linux-only (x86_64 + aarch64). The gnu linux-x64 and
  # linux-arm64 `darkline` binaries' readelf NEEDED entries are only
  # libdl.so.2, libgcc_s.so.1, libpthread.so.0, libm.so.6 and libc.so.6
  # (verified by inspecting the 0.0.0-dev-288 tarballs), so the gnu
  # tarballs + autoPatchelfHook + stdenv.cc.cc.lib suffice and the musl
  # static CLI tarballs are unnecessary. Darwin tarballs likely ship a
  # .app bundle layout and were not built/verified here, so darwin is
  # not claimed.
  # License: omitted -- no LICENSE/COPYING file was found in the tarball
  # or the upstream repo (checked the dev branch), so none is invented.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs supportedSystems (s: f nixpkgs.legacyPackages.${s});

      # === CHANGE PER BUMP: version string ===
      version = "0.0.0-dev-288";

      # === CHANGE PER BUMP: per-system tarball URL (embeds manifest sha256hex) ===
      systemToUrl = {
        "x86_64-linux" =
          "https://anoma.ly/release/darkline/files/baf17b1f0f57b760bc71230f8042dc60c7674e127f9c0c6be64e41e8e4abb503/darkline-0.0.0-dev-288-linux-x64.tar.gz";
        "aarch64-linux" =
          "https://anoma.ly/release/darkline/files/fe99fc975c010baf35e8b097857c8ef7873c943e9e6d0bbededd36858e77440f/darkline-0.0.0-dev-288-linux-arm64.tar.gz";
      };

      # === CHANGE PER BUMP: one SRI hash per system (outside pkgs scope) ===
      # manifest sha256hex: x86_64 baf17b1f0f57b760bc71230f8042dc60c7674e127f9c0c6be64e41e8e4abb503
      #                     aarch64 fe99fc975c010baf35e8b097857c8ef7873c943e9e6d0bbededd36858e77440f
      systemToHash = {
        "x86_64-linux" = "sha256-uvF7Hw9Xt2C8cSMPgELcYMdnThJ/nAxr5k5B6OSrtQM=";
        "aarch64-linux" = "sha256-/pn8l1wBC6816LCXhXyO94c8lD6ebQu+3t02hY53RA8=";
      };
    in
    {
      packages = forAllSystems (pkgs: rec {
        darkline = pkgs.stdenv.mkDerivation (finalAttrs: {
          pname = "darkline";
          inherit version;

          src = pkgs.fetchurl {
            url = systemToUrl.${pkgs.stdenv.hostPlatform.system};
            hash = systemToHash.${pkgs.stdenv.hostPlatform.system};
          };

          nativeBuildInputs = [ pkgs.autoPatchelfHook ];
          # NEEDED is only libdl/libgcc_s/libpthread/libm/libc (see top comment).
          buildInputs = [ pkgs.stdenv.cc.cc.lib ];

          dontConfigure = true;
          dontBuild = true;
          # Flat tarball (no top-level dir): unpackPhase would cd into icons/.
          dontUnpack = true;

          # Gnu tarball layout is flat: `darkline` (CLI) beside
          # `darkline-desktop`, a .desktop file and icons. Ship only the CLI.
          installPhase = ''
            runHook preInstall
            tar xzf $src
            mkdir -p $out/bin
            install -m 755 darkline $out/bin/darkline
            runHook postInstall
          '';

          doInstallCheck = true;
          installCheckPhase = ''
            runHook preInstallCheck
            $out/bin/darkline --version | grep -q "${finalAttrs.version}"
            runHook postInstallCheck
          '';

          meta = {
            description = "Headless command-line tools for PDFs (Darkline CLI)";
            homepage = "https://anoma.ly/darkline/";
            sourceProvenance = [ pkgs.lib.sourceTypes.binaryNativeCode ];
            mainProgram = "darkline";
            platforms = supportedSystems;
          };
        });

        default = darkline;
      });

      apps = forAllSystems (
        pkgs:
        let
          system = pkgs.stdenv.hostPlatform.system;
        in
        {
          darkline = {
            type = "app";
            program = "${self.packages.${system}.darkline}/bin/darkline";
          };
          default = self.apps.${system}.darkline;
        }
      );
    };
}
