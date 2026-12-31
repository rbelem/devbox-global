# blood-tla, packaged from the upstream prebuilt single-binary .tar.gz assets.
#
# Bump: take the release asset
# https://github.com/BeLazy167/blood-tla/releases/download/v<version>/<asset>,
# read its sha256 from the GitHub release asset digest, convert the hex digest
# to SRI (sha256-<base64 of the raw digest>), and update the literal version
# and systemToHash SRI declared below.
{
  description = "blood-tla - A TLA+ model checker written in Blood that turns specs into machine code";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      supportedSystems = [ "x86_64-linux" ];
      forAllSystems =
        f: nixpkgs.lib.genAttrs supportedSystems (system: f nixpkgs.legacyPackages.${system});

      # Keep this literal so repo detectors can parse it.
      version = "0.2.0";

      # Literal SRI hashes, declared OUTSIDE the pkgs scope so
      # pkgs.lib.fakeHash does not evaluate here and a bump can reset them.
      # From GitHub release asset digests (v0.2.0).
      systemToHash = {
        "x86_64-linux" = "sha256-tWQDdwFacJ5rkzTCNLXisjIGwwaWpqMZiBnTUd1Fzuk=";
      };
    in
    {
      packages = forAllSystems (pkgs: rec {
        blood-tla = pkgs.stdenv.mkDerivation rec {
          pname = "blood-tla";
          inherit version;

          src = pkgs.fetchurl {
            url = "https://github.com/BeLazy167/blood-tla/releases/download/v${version}/blood-tla-linux-x64.tar.gz";
            hash = systemToHash.${pkgs.stdenv.hostPlatform.system};
          };

          dontUnpack = true;

          # The Linux ELF is statically linked (no dynamic section,
          # per readelf -d), so no autoPatchelfHook is needed.
          nativeBuildInputs = with pkgs; [ gnutar ];

          installPhase = ''
            runHook preInstall
            mkdir -p $out/bin $out/share/doc/blood-tla $TMPDIR/extract
            tar -xzf $src -C $TMPDIR/extract
            install -m 755 $TMPDIR/extract/blood-tla $out/bin/blood-tla
            install -Dm644 $TMPDIR/extract/LICENSE $out/share/doc/blood-tla/LICENSE
            runHook postInstall
          '';

          doInstallCheck = true;
          installCheckPhase = ''
            runHook preInstallCheck
            $out/bin/blood-tla conform -help > /dev/null
            cat > $TMPDIR/T.tla <<'EOF'
            ---- MODULE T ----
            EXTENDS Integers
            VARIABLE x
            Init == x = 0
            Next == x' = IF x < 3 THEN x + 1 ELSE x
            Invariant == x >= 0
            ====
            EOF
            cat > $TMPDIR/T.cfg <<'EOF'
            INIT Init
            NEXT Next
            INVARIANT Invariant
            EOF
            (cd $TMPDIR && $out/bin/blood-tla -config T.cfg T.tla > $TMPDIR/out.txt 2>&1)
            grep -q 'No error has been found' $TMPDIR/out.txt
            runHook postInstallCheck
          '';

          meta = with pkgs.lib; {
            description = "A TLA+ model checker written in Blood that turns specs into machine code";
            homepage = "https://github.com/BeLazy167/blood-tla";
            license = licenses.mit;
            mainProgram = "blood-tla";
            platforms = supportedSystems;
          };
        };

        default = blood-tla;
      });

      apps = forAllSystems (pkgs: {
        blood-tla = {
          type = "app";
          program = "${self.packages.${pkgs.system}.blood-tla}/bin/blood-tla";
        };
        default = self.apps.${pkgs.system}.blood-tla;
      });
    };
}
