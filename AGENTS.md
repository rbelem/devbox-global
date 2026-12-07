# devbox-global

Personal development environment as a package set. `devbox.json` names the
packages; `devbox.d/<name>/flake.nix` is the derivation for a package that
needs pinning, patching or building differently.

## Before you change anything

- `bash tests/run-checks.sh` is the gate. The pre-commit hook and CI run the
  same script.
- Bump a flake with `bin/update-flake <name>`. It edits the live global copy,
  so pull the change back with
  `devbox global run config-sync -- --reverse --sync` before anything else; a
  forward sync in between clobbers the bump.
- Edit manually in the repo, then
  `devbox global run config-sync -- --sync` before `devbox global install`.
- Disable a package with `bin/disable-package <name>`; it edits the three
  files the detection contract checks.
- Stage only the files you changed, never `git add -A`.

## Reference

- Detection rules and the offline contract: `tests/detection/README.md`.
- Unattended updates, state files and recovery: `docs/usage-automation.md`.
- Every script documents itself: `bin/<script> --help`.
- Current package and line counts: `bin/repo-stats`.
