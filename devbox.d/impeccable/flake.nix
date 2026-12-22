{
  description = "impeccable - design guidance for AI coding agents";

  # release-prefix: cli-v

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;

      version = "4.13.20";
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };

          srcOrig = pkgs.fetchFromGitHub {
            owner = "pbakaus";
            repo = "impeccable";
            rev = "cli-v${version}";
            hash = "sha256-FJdXpDttlpSQFgkOvBeZpvJvGEdE8jAE2MJRmY8cLrs=";
          };

          # Inject the package-lock.json into source.
          # buildNpmPackage needs package-lock.json to use fetchNpmDeps + --offline.
          # Upstream ships a bun.lock; this is its npm rendering (lockfileVersion 3).
          # To follow an upstream release, regenerate it from that release's
          # package.json (the lock is npm's derivation of upstream's dependency
          # list, so it drifts whenever a release adds or drops a dependency —
          # 4.8.0 added @anthropic-ai/sdk and the MCP server stack):
          #   mkdir /tmp/lock && cp <upstream package.json> /tmp/lock/ \
          #     && (cd /tmp/lock && npm install --package-lock-only --ignore-scripts)
          # then copy /tmp/lock/package-lock.json here and re-resolve the
          # fetchNpmDeps hash below.
          src = pkgs.runCommand "impeccable-src" { } ''
            cp -r ${srcOrig} $out
            chmod +w $out
            cp ${./package-lock.json} $out/package-lock.json
          '';

          # Pre-fetched npm dependencies — no network needed in sandbox.
          # fetchNpmDeps needs src to be a directory containing package-lock.json.
          npmDepsSrc = pkgs.runCommand "npm-deps-src" { } ''
            mkdir -p $out
            cp ${./package-lock.json} $out/package-lock.json
          '';
          npmDeps = pkgs.fetchNpmDeps {
            name = "impeccable-npm-deps";
            src = npmDepsSrc;
            hash = "sha256-RpLZKpHczmGy8zzITxHoTbD8Ta4ZfTdt5gJqxFFW4R8=";
            # npmDepsFetcherVersion 2 skips optional deps (which would otherwise
            # be fetched from the lockfile metadata and fail on transient
            # registry errors). Required because 3.3.1+ pulls in platform-specific
            # optional deps like @anthropic-ai/claude-agent-sdk-linux-arm64-musl.
            npmDepsFetcherVersion = 2;
          };
        in
        {
          default = pkgs.buildNpmPackage {
            pname = "impeccable";
            inherit version src npmDeps;

            # Requires Node.js >= 24 per upstream package.json
            nativeBuildInputs = [ pkgs.makeWrapper ];

            # Suppress browser downloads during npm install (puppeteer, playwright)
            PUPPETEER_SKIP_BROWSER_DOWNLOAD = 1;
            PUPPETEER_SKIP_DOWNLOAD = 1;
            PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = 1;

            # No npm build step — just install deps and copy files
            dontNpmBuild = true;
            dontNpmPrune = true;

            # Skip strict peer-dep resolution — npm install runs offline against
            # fetchNpmDeps cache but 3.3.1+ peer-dep metadata needs registry access.
            # --legacy-peer-deps tells npm to ignore peer-dep conflicts instead of
            # reaching out to the registry for metadata.
            npmFlags = [ "--legacy-peer-deps" ];

            installPhase = ''
              runHook preInstall

              mkdir -p $out/lib/node_modules/impeccable
              # Strip bun's .cache — created if --no-save is not fully effective
              rm -rf node_modules/.cache 2>/dev/null || true
              cp -r cli package.json node_modules $out/lib/node_modules/impeccable/

              mkdir -p $out/bin
              makeWrapper ${pkgs.nodejs_22}/bin/node \
                $out/bin/impeccable \
                --add-flags "$out/lib/node_modules/impeccable/cli/bin/cli.js"

              runHook postInstall
            '';

            meta = with pkgs.lib; {
              description = "Design guidance for AI coding agents";
              longDescription = ''
                Design skills, commands, and anti-pattern detection for AI coding agents.
                1 skill, 24 commands, live browser iteration, and 61 deterministic detector
                rules for AI-generated frontend design.
              '';
              homepage = "https://impeccable.style";
              license = licenses.asl20;
              mainProgram = "impeccable";
              platforms = systems;
              maintainers = [ ];
            };
          };
        }
      );
    };
}
