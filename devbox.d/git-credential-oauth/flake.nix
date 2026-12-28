# git-credential-oauth, packaged from upstream prebuilt tar.gz assets.
#
# Bump: take the release asset
# https://github.com/hickford/git-credential-oauth/releases/download/v<version>/<asset>,
# read its sha256 from the GitHub release asset digest, convert the hex digest
# to SRI (sha256-<base64 of the raw digest>), and update the literal version
# and systemToHash SRI declared below.
#
# Upstream Go binary is statically linked (file: statically linked, not a
# dynamic executable, for linux_amd64 v0.19.0), so no autoPatchelfHook is used.
{
  description = "git-credential-oauth - Git credential helper using OAuth";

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
      version = "0.19.0";

      systemToTarget = {
        "x86_64-linux" = "git-credential-oauth_${version}_linux_amd64.tar.gz";
        "aarch64-linux" = "git-credential-oauth_${version}_linux_arm64.tar.gz";
        "x86_64-darwin" = "git-credential-oauth_${version}_darwin_amd64.tar.gz";
        "aarch64-darwin" = "git-credential-oauth_${version}_darwin_arm64.tar.gz";
      };

      # Literal SRI hashes, declared OUTSIDE the pkgs scope so
      # pkgs.lib.fakeHash does not evaluate here and a bump can reset them.
      # From GitHub release asset digests (v0.19.0).
      systemToHash = {
        "x86_64-linux" = "sha256-gkpjsR95iPlg2Sxpt9ID1v7tIkwZuBwVPSO6PP+ndKA=";
        "aarch64-linux" = "sha256-n/ShStOrQN3EJiBksEQIZlX8agvb2V51irTCdivGQFs=";
        "x86_64-darwin" = "sha256-NQLPPr/WlpYFQ+RsJkZJhZ9f8hZouSrUfi7ku6P2POc=";
        "aarch64-darwin" = "sha256-aT8hK/SWKSRSQLaZxidf1A+NCmcbPH5nmiBbLhMux40=";
      };
    in
    {
      packages = forAllSystems (pkgs: rec {
        git-credential-oauth = pkgs.stdenv.mkDerivation rec {
          pname = "git-credential-oauth";
          inherit version;

          src = pkgs.fetchurl {
            url = "https://github.com/hickford/git-credential-oauth/releases/download/v${version}/${
              systemToTarget.${pkgs.stdenv.hostPlatform.system}
            }";
            hash = systemToHash.${pkgs.stdenv.hostPlatform.system};
          };

          sourceRoot = ".";

          unpackPhase = ''
            runHook preUnpack
            tar -xf $src
            runHook postUnpack
          '';

          installPhase = ''
            runHook preInstall
            install -Dm755 git-credential-oauth $out/bin/git-credential-oauth
            runHook postInstall
          '';

          doInstallCheck = true;
          installCheckPhase = ''
            runHook preInstallCheck
            $out/bin/git-credential-oauth version | grep -qF "${version}"
            runHook postInstallCheck
          '';

          meta = with pkgs.lib; {
            description = "Git credential helper using OAuth";
            homepage = "https://github.com/hickford/git-credential-oauth";
            license = licenses.mit;
            mainProgram = "git-credential-oauth";
            platforms = supportedSystems;
          };
        };

        default = git-credential-oauth;
      });

      apps = forAllSystems (pkgs: {
        git-credential-oauth = {
          type = "app";
          program = "${self.packages.${pkgs.system}.git-credential-oauth}/bin/git-credential-oauth";
        };
        default = self.apps.${pkgs.system}.git-credential-oauth;
      });
    };
}
