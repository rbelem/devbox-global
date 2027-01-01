# hemoglobin, packaged from the upstream prebuilt linux tar.gz assets.
#
# Bump: take the release asset
# https://github.com/G-man3207/Hemoglobin/releases/download/v<version>/<asset>,
# read its sha256 from the GitHub release asset digest, convert the hex digest
# to SRI (sha256-<base64 of the raw digest>), and update the literal version
# and systemToHash SRI declared below.
#
# Upstream requirements (documented, no runtime check added): Linux needs
# glibc >= 2.34; x86_64 needs AVX2.
{
  description = "hemoglobin - A web browser built from scratch in Blood";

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
      version = "0.10.2";

      systemToTarget = {
        "x86_64-linux" = "hemoglobin-linux-x86_64.tar.gz";
        "aarch64-linux" = "hemoglobin-linux-aarch64.tar.gz";
      };

      # Literal SRI hashes, declared OUTSIDE the pkgs scope so
      # pkgs.lib.fakeHash does not evaluate here and a bump can reset them.
      # From GitHub release asset digests (v0.7.4).
      systemToHash = {
        "x86_64-linux" = "sha256-di7i+0AMrB/IYWNVAd/uRiqmNzpDjEfqsOuQ5ijB5Qc=";
        "aarch64-linux" = "sha256-YtOyR3obEGw+CzmuvYNvjIuxilb7EPm6ULjiTJ2wHI4=";
      };
    in
    {
      packages = forAllSystems (pkgs: rec {
        hemoglobin = pkgs.stdenv.mkDerivation rec {
          pname = "hemoglobin";
          inherit version;

          src = pkgs.fetchurl {
            url = "https://github.com/G-man3207/Hemoglobin/releases/download/v${version}/${
              systemToTarget.${pkgs.stdenv.hostPlatform.system}
            }";
            hash = systemToHash.${pkgs.stdenv.hostPlatform.system};
          };

          dontUnpack = true;

          # The Linux ELF is dynamically linked (NEEDED libm/libc only,
          # per readelf -d), so it fails on NixOS without nix-ld.
          # autoPatchelfHook (Linux only) rewrites the interpreter and
          # library RUNPATH to the Nix glibc.
          nativeBuildInputs =
            with pkgs;
            [ gnutar ] ++ lib.optional stdenv.hostPlatform.isLinux autoPatchelfHook;
          buildInputs = pkgs.lib.optional pkgs.stdenv.hostPlatform.isLinux pkgs.stdenv.cc.cc.lib;

          installPhase = ''
            runHook preInstall
            mkdir -p $out/bin $out/share $TMPDIR/extract
            tar -xzf $src -C $TMPDIR/extract
            install -m 755 $TMPDIR/extract/bin/hemo $out/bin/hemo
            install -Dm644 $TMPDIR/extract/share/applications/hemoglobin.desktop $out/share/applications/hemoglobin.desktop
            cp -r $TMPDIR/extract/share/icons $out/share/
            cp -r $TMPDIR/extract/share/metainfo $out/share/
            cp -r $TMPDIR/extract/share/doc $out/share/
            sed -i -E "s|^Exec=[^[:space:]]+|Exec=$out/bin/hemo|" $out/share/applications/hemoglobin.desktop
            runHook postInstall
          '';

          doInstallCheck = true;
          installCheckPhase = ''
            runHook preInstallCheck
            HOME=$TMPDIR $out/bin/hemo --version | grep -qF "hemo ${version}"
            HOME=$TMPDIR $out/bin/hemo --help > /dev/null
            test -f $out/share/applications/hemoglobin.desktop
            grep -q "^Exec=$out/bin/hemo" $out/share/applications/hemoglobin.desktop
            grep -q "^Exec=$out/bin/hemo --new-window" $out/share/applications/hemoglobin.desktop
            grep -q "^Exec=$out/bin/hemo --private" $out/share/applications/hemoglobin.desktop
            runHook postInstallCheck
          '';

          meta = with pkgs.lib; {
            description = "A web browser built from scratch in Blood, native to both humans and AI agents";
            homepage = "https://github.com/G-man3207/Hemoglobin";
            license = [
              licenses.gpl3Only
              licenses."unicode-30"
            ];
            mainProgram = "hemo";
            platforms = supportedSystems;
          };
        };

        default = hemoglobin;
      });

      apps = forAllSystems (pkgs: {
        hemoglobin = {
          type = "app";
          program = "${self.packages.${pkgs.system}.hemoglobin}/bin/hemo";
        };
        default = self.apps.${pkgs.system}.hemoglobin;
      });
    };
}
