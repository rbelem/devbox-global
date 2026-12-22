{
  description = "bsk - BrowserSkill CLI: lets AI agents drive your already logged-in browser via a local daemon + extension bridge";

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

      version = "0.7.1";

      # Rust target-triple naming; musl preferred on Linux (static-pie, no patchelf).
      systemToTarget = {
        "x86_64-linux" = "x86_64-unknown-linux-musl";
        "aarch64-linux" = "aarch64-unknown-linux-musl";
        "x86_64-darwin" = "x86_64-apple-darwin";
        "aarch64-darwin" = "aarch64-apple-darwin";
      };

      # From GitHub release API assets[].digest (cli-v0.7.1).
      systemToHash = {
        "x86_64-linux" = "sha256-eeHvbYZ1JYVDDJuvSau8PbzjWmopt3JUxnAb6OSVQP4=";
        "aarch64-linux" = "sha256-y6Fw1XH+0M1Gj6HgaU+I1lm1LcjU7qu7IQe8O8RyPgA=";
        "x86_64-darwin" = "sha256-vjpypAfUevHuqh2BaK2hD7pRTuHd7cJnrAvW/LB7dLQ=";
        "aarch64-darwin" = "sha256-W1qCMtsvYPMqGf7lwG10SGnuLsM2x3uwKM5OFDNbP+I=";
      };
    in
    {
      packages = forAllSystems (pkgs: rec {
        bsk = pkgs.stdenv.mkDerivation rec {
          pname = "bsk";
          inherit version;

          src = pkgs.fetchurl {
            url = "https://github.com/Tencent/BrowserSkill/releases/download/cli-v${version}/bsk-v${version}-${
              systemToTarget.${pkgs.stdenv.hostPlatform.system}
            }.tar.gz";
            hash = systemToHash.${pkgs.stdenv.hostPlatform.system};
          };

          dontUnpack = true;

          installPhase = ''
            runHook preInstall
            mkdir -p $out/bin
            tar xzf $src
            install -m755 bsk $out/bin/bsk
            runHook postInstall
          '';

          meta = with pkgs.lib; {
            description = "BrowserSkill CLI: browser automation bridge between AI agents and your logged-in browser";
            homepage = "https://github.com/Tencent/BrowserSkill";
            license = licenses.mit;
            mainProgram = "bsk";
            platforms = supportedSystems;
          };
        };

        default = bsk;
      });
    };
}
