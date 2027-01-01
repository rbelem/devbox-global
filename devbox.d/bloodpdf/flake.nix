# bloodpdf, packaged from the upstream prebuilt single-binary .tar.gz assets.
#
# Bump: take the release asset
# https://github.com/ilyasakin/bloodpdf/releases/download/v<version>/<asset>,
# read its sha256 from the GitHub release asset digest, convert the hex digest
# to SRI (sha256-<base64 of the raw digest>), and update the literal version
# and systemToHash SRI declared below.
{
  description = "bloodpdf - HTML to PDF converter written in Blood";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      forAllSystems =
        f: nixpkgs.lib.genAttrs supportedSystems (system: f nixpkgs.legacyPackages.${system});

      # Keep this literal so repo detectors can parse it.
      version = "1.8.0";

      systemToTarget = {
        "x86_64-linux" = "bloodpdf-v${version}-linux-x86_64.tar.gz";
        "aarch64-linux" = "bloodpdf-v${version}-linux-arm64.tar.gz";
        "aarch64-darwin" = "bloodpdf-v${version}-darwin-arm64.tar.gz";
      };

      # Literal SRI hashes, declared OUTSIDE the pkgs scope so
      # pkgs.lib.fakeHash does not evaluate here and a bump can reset them.
      # From GitHub release asset digests (v1.4.0).
      systemToHash = {
        "x86_64-linux" = "sha256-5TeWGL6xuEY8ogba6UFrs8y7ETAo5UfM/UhrAhMaRp8=";
        "aarch64-linux" = "sha256-ZO/Lwna08WxWjOI8gEeLbLWHZ+gZRXWjk54QbadKwjI=";
        "aarch64-darwin" = "sha256-i+7YDNybFifzG3HZUnJnAJKPmxY2dQbmJPs4sx4d638=";
      };
    in
    {
      packages = forAllSystems (pkgs: rec {
        bloodpdf = pkgs.stdenv.mkDerivation rec {
          pname = "bloodpdf";
          inherit version;

          src = pkgs.fetchurl {
            url = "https://github.com/ilyasakin/bloodpdf/releases/download/v${version}/${
              systemToTarget.${pkgs.stdenv.hostPlatform.system}
            }";
            hash = systemToHash.${pkgs.stdenv.hostPlatform.system};
          };

          dontUnpack = true;

          # The Linux ELF is dynamically linked (NEEDED libm/libc only,
          # per readelf -d), so it fails on NixOS without nix-ld.
          # autoPatchelfHook (Linux only) rewrites the interpreter and
          # library RUNPATH to the Nix glibc. Not used on Darwin.
          nativeBuildInputs =
            with pkgs;
            [ gnutar ] ++ lib.optional stdenv.hostPlatform.isLinux autoPatchelfHook;
          buildInputs = pkgs.lib.optional pkgs.stdenv.hostPlatform.isLinux pkgs.stdenv.cc.cc.lib;

          installPhase = ''
            runHook preInstall
            mkdir -p $out/bin $TMPDIR/extract
            tar -xzf $src -C $TMPDIR/extract
            install -m 755 $TMPDIR/extract/bloodpdf $out/bin/bloodpdf
            runHook postInstall
          '';

          doInstallCheck = true;
          installCheckPhase = ''
            runHook preInstallCheck
            HOME=$TMPDIR $out/bin/bloodpdf --version | grep -qF "bloodpdf ${version}"
            HOME=$TMPDIR $out/bin/bloodpdf --help > /dev/null
            printf '<h1>hi</h1>' | HOME=$TMPDIR $out/bin/bloodpdf --stdin -o $TMPDIR/smoke.pdf --json
            head -c 5 $TMPDIR/smoke.pdf | grep -q '%PDF-'
            runHook postInstallCheck
          '';

          meta = with pkgs.lib; {
            description = "HTML to PDF converter written in Blood";
            homepage = "https://github.com/ilyasakin/bloodpdf";
            license = licenses.mit;
            mainProgram = "bloodpdf";
            platforms = supportedSystems;
          };
        };

        default = bloodpdf;
      });

      apps = forAllSystems (pkgs: {
        bloodpdf = {
          type = "app";
          program = "${self.packages.${pkgs.system}.bloodpdf}/bin/bloodpdf";
        };
        default = self.apps.${pkgs.system}.bloodpdf;
      });
    };
}
