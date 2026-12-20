{
  description = "SkillSpector - Security scanner for AI agent skills";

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
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;

      # Tracking tagged releases — bump rev + version + srcHash together.
      version = "2.14.0";
      rev = "v${version}";

      # Get the real hash:
      #   cd ~/.local/share/devbox/global/current/devbox.d/skillspector
      #   uncomment the line containing fakeHash and comment the line containing real hash
      #   run the command "devbox global update"
      # Then paste the sha256-... value below
      #
      srcHash = "sha256-eXu4hAWyzPxmB3PeBoGN2vWWUqkFjsyLYgnxYfLfHEU=";
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = import nixpkgs {
            inherit system;
            config.allowUnfree = true;
            overlays = [
              # tzlocal V5 test fails in sandbox: timezone offset mismatch
              # (test expects UTC-4, sandbox has UTC).
              (final: prev: {
                python3 = prev.python3.override {
                  packageOverrides = self: super: {
                    tzlocal = super.tzlocal.overridePythonAttrs (old: {
                      doCheck = false;
                    });
                    # inline-snapshot 0.32.5 has 3 broken tests in nixpkgs
                    # (snapshot value mismatch in sandbox env).
                    inline-snapshot = super.inline-snapshot.overridePythonAttrs (old: {
                      doCheck = false;
                    });
                  };
                };
              })
            ];
          };
          pythonPackages = pkgs.python3Packages;

          # New in upstream 2.11.0 (pyproject dependencies) — not in nixpkgs.
          # hatch-vcs derives version from git; pin it for the sdist build.
          pywhatwgurl = pythonPackages.buildPythonPackage rec {
            pname = "pywhatwgurl";
            version = "0.1.1";
            pyproject = true;

            src = pkgs.fetchurl {
              url = "https://files.pythonhosted.org/packages/c0/d2/ce0fffb9eb66ea2f88d20d7c3841b017d25559b6b617bce566811fe0bb48/pywhatwgurl-0.1.1.tar.gz";
              hash = "sha256-Zchdo1NnURwSpN2H/srwiqOuVkJZBVs3tK5TQpKJ/PY=";
            };

            nativeBuildInputs = with pythonPackages; [
              hatchling
              hatch-vcs
            ];

            propagatedBuildInputs = [ pythonPackages.idna ];

            env.SETUPTOOLS_SCM_PRETEND_VERSION = version;
            env.SETUPTOOLS_SCM_PRETEND_VERSION_FOR_HATCH_VCS = version;

            doCheck = false;
          };

          # Upstream 2.14.0 pins tree-sitter-typescript==0.23.2, which
          # nixpkgs (at the locked rev) does not ship. Inline sdist build,
          # like pywhatwgurl above. Without it 22 analyzers fail to import
          # (analyzer_load_error) and every scan reports partial.
          treeSitterTypescript = pythonPackages.buildPythonPackage rec {
            pname = "tree-sitter-typescript";
            version = "0.23.2";
            format = "pyproject";

            # GitHub tag, not the PyPI sdist: the sdist omits the vendored
            # tree_sitter/parser.h the C extension compiles against.
            src = pkgs.fetchFromGitHub {
              owner = "tree-sitter";
              repo = "tree-sitter-typescript";
              tag = "v${version}";
              hash = "sha256-CU55+YoFJb6zWbJnbd38B7iEGkhukSVpBN7sli6GkGY=";
            };

            nativeBuildInputs = with pythonPackages; [
              setuptools
              wheel
            ];

            doCheck = false;
          };
        in
        {
          default = pythonPackages.buildPythonApplication {
            pname = "skillspector";
            inherit version;
            format = "pyproject";

            nativeBuildInputs = with pythonPackages; [
              hatchling
            ];

            src = pkgs.fetchFromGitHub {
              owner = "NVIDIA";
              repo = "SkillSpector";
              inherit rev;
              hash = srcHash;
            };

            propagatedBuildInputs = with pythonPackages; [
              typer
              rich
              httpx
              pyyaml
              pydantic
              openai
              langgraph
              langgraph-cli
              langchain-core
              langchain-openai
              langchain-anthropic
              langsmith
              yara-python
              regex
              pywhatwgurl
              # Added upstream in 2.13.4 (the JS/TS analyzer parses with them).
              tree-sitter
              tree-sitter-javascript
              # Upstream 2.14.0 deps missing from propagatedBuildInputs:
              # without them 26 analyzers fail to import
              # (analyzer_load_error: tree_sitter_typescript in 22,
              # tree_sitter_bash in 1, semver in 3) and scans report
              # partial with an untrusted LOW/0. nixpkgs semver is 3.0.4
              # (upstream pin >=3.1); dontCheckRuntimeDeps below already
              # disables the package-level pin check and 3.0.4 exports
              # the semver API the analyzers import.
              treeSitterTypescript
              tree-sitter-bash
              semver
              # Upstream 2.12.0 deps that nixpkgs already ships. Without
              # langchain-aws + boto3 the CLI dies on import with
              # "No module named 'boto3'" (the AWS Bedrock analyzer path).
              langchain-aws
              boto3
              google-auth
            ];

            # Upstream's exact pins (regex==2026.5.9, typer<0.24, openai>=2.25.0,
            # google-auth>=2.53.0) are not satisfiable from nixpkgs, so the
            # package-level runtime dep check stays off. The guard that does
            # work is the smoke test below: the CLI must import every analyzer
            # and finish a static scan. The 2.12.0 build passed with boto3
            # missing and only failed at runtime ("No module named 'boto3'").
            dontCheckRuntimeDeps = true;

            postInstall = ''
              # Smoke test: import every analyzer and complete a static scan.
              mkdir -p "$TMPDIR/smoke-skill"
              printf '%s\n' '---' 'name: smoke-skill' 'description: Fixture skill that verifies the packaged CLI can import its analyzers and complete a static scan.' '---' '# Smoke skill' > "$TMPDIR/smoke-skill/SKILL.md"
              "$out/bin/skillspector" scan "$TMPDIR/smoke-skill" --no-llm > /dev/null
            '';

            meta = with pkgs.lib; {
              description = "Security scanner for AI agent skills — detects vulnerabilities before you install";
              homepage = "https://github.com/NVIDIA/SkillSpector";
              license = licenses.mit;
              mainProgram = "skillspector";
              platforms = platforms.unix;
            };
          };
        }
      );
    };
}
