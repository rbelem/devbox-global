{
  description = "hunk - Review-first terminal diff viewer for agent-authored changesets";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAllSystems =
        f: nixpkgs.lib.genAttrs supportedSystems (system: f nixpkgs.legacyPackages.${system});

      version = "0.26.0";

      systemToTarget = {
        "x86_64-linux" = "linux-x64";
        "aarch64-linux" = "linux-arm64";
        "x86_64-darwin" = "darwin-x64";
        "aarch64-darwin" = "darwin-arm64";
      };

      systemToHash = {
        "x86_64-linux" = "sha256-PtmrS1rX+m8poNSSVrYCaWjtVPt1biJO19w5LOGsUsA=";
        "aarch64-linux" = "sha256-YxmwEgu59iHujuPZGdIPD0rzguIe1nXBDaWTZsXzuOM=";
        "x86_64-darwin" = "sha256-CVtf+W6B7CC8Pdgji0uA4Ps5pNfOeccpxLTLJ90HDs0=";
        "aarch64-darwin" = "sha256-pURE5Nr62+Y+8iIaTZGsrdn/n/Zxcb7IimvS9nuNVUM=";
      };
    in
    {
      packages = forAllSystems (pkgs: rec {
        hunk = pkgs.stdenv.mkDerivation rec {
          pname = "hunk";
          inherit version;

          src = pkgs.fetchurl {
            url = "https://github.com/modem-dev/hunk/releases/download/v${version}/hunkdiff-${
              systemToTarget.${pkgs.stdenv.hostPlatform.system}
            }.tar.gz";
            hash = systemToHash.${pkgs.stdenv.hostPlatform.system};
          };

          # Bun-compiled binaries have embedded data that strip/patchelf corrupts.
          dontUnpack = true;
          dontStrip = true;
          dontPatchELF = true;

          nativeBuildInputs = [ pkgs.gnutar ];

          installPhase = ''
            runHook preInstall
            mkdir -p $out/bin
            tar xzf $src
            install -m755 hunkdiff-*/hunk $out/bin/hunk
            runHook postInstall
          '';

          meta = with pkgs.lib; {
            description = "Review-first terminal diff viewer for agent-authored changesets";
            homepage = "https://github.com/modem-dev/hunk";
            license = licenses.agpl3Plus;
            mainProgram = "hunk";
            platforms = supportedSystems;
          };
        };

        default = hunk;
      });

      apps = forAllSystems (pkgs: {
        hunk = {
          type = "app";
          program = "${self.packages.${pkgs.system}.hunk}/bin/hunk";
        };
        default = self.apps.${pkgs.system}.hunk;
      });
    };
}
