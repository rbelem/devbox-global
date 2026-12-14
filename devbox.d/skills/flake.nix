{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs, ... }:
    let
      systems = [ "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          version = "1.11.0";
          src = pkgs.fetchFromGitHub {
            owner = "vercel-labs";
            repo = "skills";
            rev = "v${version}";
            hash = "sha256-47CkmTmZz4y48XY4RCTQylELMxalOEHh9jiK1UDfI70=";
          };

        in
        {
          default = pkgs.skills.overrideAttrs (oldAttrs: {
            inherit version src;
            pnpmDeps = pkgs.fetchPnpmDeps {
              inherit (oldAttrs) pname;
              inherit version src;
              # Bumped fetcherVersion 3 → 4: pnpm_11 in current nixpkgs
              # nixos-unstable rejects fetcherVersion 3 ("is no longer
              # supported").
              fetcherVersion = 4;
              # Pin to pnpm_10: the skills v1.5.19 repo ships a
              # pnpm-lock.yaml in v9 format. pnpm_11 (nixpkgs default)
              # raises ERR_PNPM_LOCKFILE_CONFIG_MISMATCH on it.
              # pnpm_9 is marked insecure in current nixpkgs.
              pnpm = pkgs.pnpm_10;
              hash = "sha256-fQxMe1YIZHQDTWQ+y+2O8I6QV8J/rkGiMFmSo+y6vSg=";
            };
          });
        }
      );
    };
}
