{
  description = "ble.sh nightly build";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};

          src = pkgs.fetchFromGitHub {
            owner = "rbelem";
            repo = "ble.sh";
            rev = "9551f34683f5060e90a108954ae67ca066f22ca4";
            hash = "sha256-Y+abQRrqoR/15xgFI6GnKHfYQuaaGJo+Tz4WQhJ+wPw=";
          };

          # The contrib submodule pin (gitlink) in the ble.sh tree. GitHub
          # archives do not include submodule contents, and the GNUmakefile
          # unconditionally includes contrib/contrib.mk, so the pinned
          # contrib tree is copied into the source before building.
          contribSrc = pkgs.fetchFromGitHub {
            owner = "akinomyoga";
            repo = "blesh-contrib";
            rev = "d2109203480a7dfe1dead5f5f8f9f15a9146c90d";
            hash = "sha256-4uwiT6y+P17f8OvTXCVSCGYFPuNB1uRBN3MvKg60lBU=";
          };

          version = "0.4.0-devel4";
        in
        {
          default = pkgs.stdenv.mkDerivation {
            pname = "blesh";
            inherit version src;

            nativeBuildInputs = [
              pkgs.gawk
              pkgs.gnumake
            ];

            # No .git directory exists in the fetched archive, and the
            # GNUmakefile refuses to build without a commit id, so both
            # git variables are passed on the make command line.
            buildPhase = ''
              runHook preBuild

              rm -rf contrib
              cp -r ${contribSrc} contrib
              chmod -R u+w contrib

              make -f GNUmakefile all BLE_GIT_COMMIT_ID=9551f34683f5 BLE_GIT_BRANCH=master

              runHook postBuild
            '';

            installPhase = ''
              runHook preInstall

              mkdir -p "$out/share/blesh"
              cp -r out/* "$out/share/blesh/"
              cp -r blood "$out/share/blesh/blood"

              mkdir -p "$out/share/blesh/lib"
              cat <<EOF >"$out/share/blesh/lib/_package.bash"
              _ble_base_package_type=nix

              function ble/base/package:nix/update {
                echo "Ble.sh is installed by Nix. You can update it in the flake." >&2
                return 1
              }
              EOF

              runHook postInstall
            '';

            postInstall = ''
              mkdir -p "$out/bin"
              cat <<EOF > "$out/bin/blesh-share"
              #!${pkgs.runtimeShell}
              echo "$out/share/blesh"
              EOF
              chmod +x "$out/bin/blesh-share"
            '';

            meta = {
              homepage = "https://github.com/rbelem/ble.sh";
              description = "Bash Line Editor — nightly build";
              mainProgram = "blesh-share";
              license = pkgs.lib.licenses.bsd3;
              platforms = pkgs.lib.platforms.unix;
            };
          };
        }
      );
    };
}
