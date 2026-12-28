# bloodwright, packaged from the upstream git tag v0.1.0-alpha.0 (the JS
# package in packages/bloodwright, npm name bloodwright-core).
#
# Why this pin: upstream has no GitHub releases and only one git tag,
# v0.1.0-alpha.0, so the tagged source is pinned (like playwright-cli /
# codegraph). The npm bloodwright-core 0.1.0-alpha.1 build is untagged in
# git, so it is not pinned here.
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
      version = "0.1.0-alpha.0";

      # Literal SRI hashes, declared OUTSIDE the pkgs scope so
      # pkgs.lib.fakeHash does not evaluate here and a bump can reset them.
      srcHash = "sha256-dvKC3tDdOlJCzVhpC5OU+bgGhgdaiISXCsSqaATtsH8=";
      npmDepsHash = "sha256-d3S1T//LRVhrtCr3uIRhnH7SrPiEcqIarQtA8TphNZM=";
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

          # The v0.1.0-alpha.0 tag ships no bin/cli.js (the CLI arrives in
          # the untagged 0.1.0-alpha.1), so buildNpmPackage installs no
          # bloodwright executable. Until upstream tags a release with a
          # bin, add a transparent shim that only answers --help/--version
          # and refuses other commands. It is skipped automatically once
          # the upstream package installs its own bin.
          postInstall = ''
                if [ ! -e "$out/bin/bloodwright" ]; then
                  mkdir -p "$out/bin"
                  cat > "$out/bin/bloodwright" <<'EOS'
              #!/usr/bin/env bash
              case "''${1:-}" in
                  --help|-h|"")
                    echo "bloodwright-core ${version} -- library-only Playwright drop-in at this tag."
                    echo "Upstream ships no CLI here; the bloodwright CLI arrives in 0.1.0-alpha.1."
                    ;;
                  --version|-v)
                    echo "${version}"
                    ;;
                  *)
                    echo "bloodwright: no CLI commands exist in bloodwright-core ${version} (library only at this tag)" >&2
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
