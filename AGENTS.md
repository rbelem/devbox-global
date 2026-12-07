# devbox-global

My personal development environment as a package set: `devbox.json` names the
packages, `devbox.d/<name>/flake.nix` is the derivation for the ones that need
pinning, patching or building differently.

## Where things are

| Path | What it holds |
|---|---|
| `devbox.d/<name>/flake.nix` | one derivation per package that needs more than the registry gives |
| `bin/update-flake` | compares every enabled flake against its upstream release and bumps it |
| `bin/flake-detect.py` | the detection half of `update-flake`: the repository, the version and the release line of a flake |
| `bin/vet-flakes` | a read-only lint over every `devbox.d/*/flake.nix` (statix + a nix parse) |
| `bin/refresh-detection` | refreshes a bumped flake's detection fixture and `expected.tsv` row, then verifies the contract |
| `bin/usage-profile` | evdev usage sensor, learned quiet windows, the idle gate |
| `bin/system-update` | idle-gated devbox-global + nix-config update pipeline, atomic commits |
| `bin/setup-user-services` | writes the user systemd unit for the process-compose supervisor that runs the devbox services |
| `bin/secrets-cache` | the Bitwarden SM cache loader shared by `bin/init-hook` and that unit |
| `docs/usage-automation.md` | how the unattended updater works, its state and its recovery recipes |
| `tests/detection/` | the offline test of the detection, and the contract it checks against |
| `tests/update/` | the offline tests of the update path (the version spelling, the hash resolution) |
| `tests/usage/` | offline tests of the sensor, the gate and the update pipeline |
| `tests/run-checks.sh` | every check in one place; the pre-commit hook and CI both call it |

**The rules the detection follows** (release line, newest version in a line,
pre-releases, SHA-pinned sources) are written down in
[`tests/detection/README.md`](tests/detection/README.md). Read it before
changing `bin/flake-detect.py` or the contract in
`tests/detection/expected.tsv`.

## Working on a flake

- **Read this section before touching ANY flake.** Two copies exist (repo and
  the live global dir); editing only one leaves the profile pointing at the old
  store path even when install reports success. The sync rules below apply to
  both manual edits and `bin/update-flake`.
- **Bump a version** with `bin/update-flake <name>` - it writes the version,
  the hashes and the lock. The `update-flake-workflow` skill has the
  procedure, the hash fields per package and the recovery recipes.
- **The script edits the GLOBAL copy** (`$(devbox global path)`), not the
  repo. After a bump, pull the change back before doing anything else:
  `devbox global run config-sync -- --reverse --sync`. A forward sync in
  between clobbers the bump.
- **Manual edits** go the other way: edit the repo, then
  `devbox global run config-sync -- --sync` before `devbox global install`.
- **Stage only what you changed**: `git add devbox.d/<name>/flake.nix
  devbox.d/<name>/flake.lock`, never `git add -A`.

## Unattended updates

`bin/system-update` runs the devbox-global and nix-config update commands
only while the machine is idle inside a quiet window learned by
`bin/usage-profile`. The pipeline never overwrites work in progress: a repo
with uncommitted tracked changes is skipped, each repo change gets its own
commit, and a failed check leaves the tree dirty with nothing committed.
The full behaviour, the state files and the recovery recipes are in
[`docs/usage-automation.md`](docs/usage-automation.md).

## User services

One user unit runs the machine's background daemons. `process-compose.service`
is the devbox global services supervisor — the same `process-compose.yml`
`devbox services up` runs, with the API port pinned so `pc` and
`devbox global services ls` find it. It owns opencode and hc too: both are
processes in that file, not units of their own.
`devbox global run setup-user-services` writes the unit into
`~/.config/systemd/user/` and is idempotent, so rerunning it is how an edit to
the unit in that script reaches the live unit; a run that changes nothing
leaves the running supervisor alone. A supervisor started by hand holds the
API port; `--takeover` stops it first, and without the flag the script writes
and enables the unit but does not start the supervisor. The opencode unit the
script used to write is retired on install, because two owners would start two
servers.

The unit sources `bin/secrets-cache` before starting, and `bin/init-hook`
sources the same file, so the SM manifest, the TTL, the token lookup and the
aliases have one owner. A unit starts without secrets when the login keyring
has not been unlocked yet; the journal names the missing cache.

The `sudo` commands need the narrow NOPASSWD rule in
`nix-config/nixos/hosts/book3/default.nix`; it only exists after the next
rebuild. Until then the pipeline stops at the `needs-sudo` phase and keeps
the flake commit.

## Checks

```bash
bash tests/run-checks.sh     # everything, offline
```

The pre-commit hook (`.githooks/pre-commit`, installed with
`git config core.hooksPath .githooks`) and CI
(`.github/workflows/checks.yml`) run the same script. The detection tests
never touch the network: the upstream data they compare against is recorded
in `tests/detection/fixtures/`, refreshed with
`python3 tests/detection/capture-fixtures.py`.

A new statix finding in a flake fails the lint, and so does an unformatted
one (`nixfmt` every flake you touch). Flakes whose findings were accepted as
pre-existing are listed in `tests/known-lint-findings.txt`; that list is empty
today, so every finding fails.
