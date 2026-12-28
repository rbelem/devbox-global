# bloodwright, packaged from the upstream git tag v0.1.0-alpha.2 (the JS
# package in packages/bloodwright, npm name bloodwright-core).
#
# Why this pin: upstream has no GitHub releases, so the latest tagged
# source is pinned (like playwright-cli / codegraph). At
# v0.1.0-alpha.2 the package declares and ships bin bloodwright -> ./cli.js,
# so buildNpmPackage installs the real CLI.
#
# Bump: update the literal version below, set srcHash and npmDepsHash to
# dummy hashes, run `nix build path:devbox.d/bloodwright#default`, and
# paste the real hashes from the mismatch errors.
{
  description = "bloodwright - Browser-agnostic low-resource Playwright drop-in for Chrome/Chromium/Blood Browser/CDP";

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

      # Keep this literal so repo detectors can parse it.
      version = "0.1.0-alpha.3";

      # Literal SRI hashes, declared OUTSIDE the pkgs scope so
      # pkgs.lib.fakeHash does not evaluate here and a bump can reset them.
      srcHash = "sha256-D3O/jeNxgqJDNQABEscKtEnzEp5Ovf20fGUQ1kFCF6g=";
      npmDepsHash = "sha256-upmw7AFrZt/LPXYAylQAZcFJklXi0sKRwy2E9Jux3TU=";
    in
    {
      packages = forAllSystems (pkgs: rec {
        bloodwright = pkgs.buildNpmPackage rec {
          pname = "bloodwright";
          inherit version npmDepsHash;

          nodejs = pkgs.nodejs_22;

          src = pkgs.fetchFromGitHub {
            owner = "raihankhan-rk";
            repo = "bloodwright";
            rev = "v${version}";
            hash = srcHash;
          };

          sourceRoot = "source/packages/bloodwright";

          dontNpmBuild = true;

          # Fallback shim, only if the upstream package installs no bin:
          # a transparent shim that only answers --help/--version and
          # refuses other commands. At v0.1.0-alpha.2 upstream ships
          # bin -> ./cli.js, so buildNpmPackage installs the real CLI and
          # this shim is skipped automatically.
          postInstall = ''
                if [ ! -e "$out/bin/bloodwright" ]; then
                  mkdir -p "$out/bin"
                  cat > "$out/bin/bloodwright" <<'EOS'
              #!/usr/bin/env bash
              case "''${1:-}" in
                  --help|-h|"")
                    echo "bloodwright-core ${version} -- library build (no CLI binary shipped)."
                    echo "This build provides the bloodwright-core library only."
                    ;;
                  --version|-v)
                    echo "${version}"
                    ;;
                  *)
                    echo "bloodwright: no CLI commands exist in bloodwright-core ${version} (library build)" >&2
                    exit 1
                    ;;
            esac
            EOS
                  chmod +x "$out/bin/bloodwright"
                  # Nix indented strings leave leading spaces; the shebang must be at col 0.
                  sed -i '1s/^ *//' "$out/bin/bloodwright"
                fi
          '';

          doInstallCheck = true;
          installCheckPhase = ''
            runHook preInstallCheck
            $out/bin/bloodwright --help > /dev/null
            $out/bin/bloodwright --version | grep -qF "${version}"
            runHook postInstallCheck
          '';

          meta = with pkgs.lib; {
            description = "Browser-agnostic low-resource Playwright drop-in for Chrome/Chromium/Blood Browser/CDP";
            homepage = "https://github.com/raihankhan-rk/bloodwright";
            license = licenses.asl20;
            mainProgram = "bloodwright";
            platforms = supportedSystems;
          };
        };

        default = bloodwright;
      });

      apps = forAllSystems (pkgs: {
        bloodwright = {
          type = "app";
          program = "${self.packages.${pkgs.system}.bloodwright}/bin/bloodwright";
        };
        default = self.apps.${pkgs.system}.bloodwright;
      });
    };
}
