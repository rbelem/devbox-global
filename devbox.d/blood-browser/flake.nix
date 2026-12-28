# blood-browser, packaged from the upstream prebuilt single-binary .gz assets.
#
# Bump: take the release asset
# https://github.com/context-dot-dev/blood-browser/releases/download/v<version>/<asset>,
# read its sha256 from the GitHub release asset digest, convert the hex digest
# to SRI (sha256-<base64 of the raw digest>), and update the literal version
# and systemToHash SRI declared below.
#
# Upstream requirements (documented, no runtime check added): Linux needs
# glibc >= 2.28; x86_64 needs AVX2; arm64 needs Armv8.2 dot-product.
{
  description = "blood-browser - A headless browser written from scratch in Blood";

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
      version = "0.1.12";

      systemToTarget = {
        "x86_64-linux" = "blood-browser-linux-x64.gz";
        "aarch64-linux" = "blood-browser-linux-arm64.gz";
        "aarch64-darwin" = "blood-browser-macos-arm64.gz";
      };

      # Literal SRI hashes, declared OUTSIDE the pkgs scope so
      # pkgs.lib.fakeHash does not evaluate here and a bump can reset them.
      # From GitHub release asset digests (v0.1.5).
      systemToHash = {
        "x86_64-linux" = "sha256-hnHCgFdfi1aIafAsLcUchDOLy+SozW/zWWQeqdOm/Sw=";
        "aarch64-linux" = "sha256-goDZEcpLEj13C9rnMAZgKLlJN32jWM6eikDSFzl69Ek=";
        "aarch64-darwin" = "sha256-6P3TGF+p65Xhmt0uY1PLpJoHi17rzwAvWPNS9jjRhb0=";
      };
    in
    {
      packages = forAllSystems (pkgs: rec {
        blood-browser = pkgs.stdenv.mkDerivation rec {
          pname = "blood-browser";
          inherit version;

          src = pkgs.fetchurl {
            url = "https://github.com/context-dot-dev/blood-browser/releases/download/v${version}/${
              systemToTarget.${pkgs.stdenv.hostPlatform.system}
            }";
            hash = systemToHash.${pkgs.stdenv.hostPlatform.system};
          };

          dontUnpack = true;

          # The gunzipped Linux ELF is dynamically linked (interp
          # /lib64/ld-linux-x86-64.so.2; NEEDED libm/libdl/libpthread/libc
          # only, per file/readelf -d/ldd), so it fails on NixOS without
          # nix-ld. autoPatchelfHook (Linux only) rewrites the interpreter
          # and library RUNPATH to the Nix glibc. Not used on Darwin.
          nativeBuildInputs =
            with pkgs;
            [ gzip ] ++ lib.optional stdenv.hostPlatform.isLinux autoPatchelfHook;
          buildInputs = pkgs.lib.optional pkgs.stdenv.hostPlatform.isLinux pkgs.stdenv.cc.cc.lib;

          installPhase = ''
            runHook preInstall
            mkdir -p $out/bin
            gunzip -c $src > $out/bin/blood-browser
            chmod 755 $out/bin/blood-browser
            runHook postInstall
          '';

          doInstallCheck = true;
          installCheckPhase = ''
            runHook preInstallCheck
            HOME=$TMPDIR $out/bin/blood-browser version | grep -qF "${version}"
            HOME=$TMPDIR $out/bin/blood-browser --help > /dev/null
            runHook postInstallCheck
          '';

          meta = with pkgs.lib; {
            description = "A headless browser written from scratch in Blood: HTML, Markdown, screenshots, Playwright, Puppeteer, Selenium and MCP in one file";
            homepage = "https://github.com/context-dot-dev/blood-browser";
            license = licenses.mit;
            mainProgram = "blood-browser";
            platforms = supportedSystems;
          };
        };

        default = blood-browser;
      });

      apps = forAllSystems (pkgs: {
        blood-browser = {
          type = "app";
          program = "${self.packages.${pkgs.system}.blood-browser}/bin/blood-browser";
        };
        default = self.apps.${pkgs.system}.blood-browser;
      });
    };
}
