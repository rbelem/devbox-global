# orchard, packaged from the upstream prebuilt Linux release tarballs.
#
# Bump: take the release asset
# https://github.com/OrchardLinux/tools/releases/download/v<version>/Orchard-linux-<arch>.tar.gz,
# read its sha256 from the GitHub release asset digest, convert the hex digest
# to SRI (sha256-<base64 of the raw digest>), and update the literal version
# and systemToHash SRI declared below.
{
  description = "orchard - Install a system on your iPad or iPhone, and start it";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems =
        f: nixpkgs.lib.genAttrs supportedSystems (system: f nixpkgs.legacyPackages.${system});

      # Keep this literal so repo detectors can parse it.
      version = "0.4.81";

      systemToTarget = {
        "x86_64-linux" = "x86_64";
        "aarch64-linux" = "aarch64";
      };

      # Literal SRI hashes, declared OUTSIDE the pkgs scope so
      # pkgs.lib.fakeHash does not evaluate here and a bump can reset them.
      # From GitHub release asset digests (v0.4.81).
      systemToHash = {
        "x86_64-linux" = "sha256-6aQRRoeg6iQRDahYYPeLV1RpxdnOH2JkjbFjq7ZPQpc=";
        "aarch64-linux" = "sha256-OG61Y+8Rrd/n+jWttuSdAUeboKJ2ycc4DM3FkRw2Uok=";
      };
    in
    {
      packages = forAllSystems (pkgs: rec {
        orchard = pkgs.stdenv.mkDerivation rec {
          pname = "orchard";
          inherit version;

          src = pkgs.fetchurl {
            url = "https://github.com/OrchardLinux/tools/releases/download/v${version}/Orchard-linux-${
              systemToTarget.${pkgs.stdenv.hostPlatform.system}
            }.tar.gz";
            hash = systemToHash.${pkgs.stdenv.hostPlatform.system};
          };

          dontUnpack = true;

          nativeBuildInputs = with pkgs; [
            autoPatchelfHook
            gnutar
          ];

          buildInputs = with pkgs; [
            libxcb
            libxkbcommon
            stdenv.cc.cc.lib
          ];

          installPhase = ''
            runHook preInstall
            mkdir -p $out/bin $out/share/applications $TMPDIR/extract
            tar -xzf $src -C $TMPDIR/extract
            install -m755 $TMPDIR/extract/orchard $out/bin/orchard
            install -Dm644 $TMPDIR/extract/applications/orchard.desktop $out/share/applications/orchard.desktop
            cp -r $TMPDIR/extract/icons $out/share/icons
            runHook postInstall
          '';

          doInstallCheck = true;
          installCheckPhase = ''
            runHook preInstallCheck
            export HOME="$TMPDIR"
            $out/bin/orchard --version | grep -q "${version}"
            runHook postInstallCheck
          '';

          meta = with pkgs.lib; {
            description = "Install a system on your iPad or iPhone, and start it";
            homepage = "https://github.com/OrchardLinux/tools";
            license = licenses.gpl2Plus;
            mainProgram = "orchard";
            platforms = supportedSystems;
          };
        };

        default = orchard;
      });

      apps = forAllSystems (pkgs: {
        orchard = {
          type = "app";
          program = "${self.packages.${pkgs.system}.orchard}/bin/orchard";
        };
        default = self.apps.${pkgs.system}.orchard;
      });
    };
}
