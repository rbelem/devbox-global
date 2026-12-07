# Unattended updates during idle windows

`bin/system-update` refreshes the devbox global profile and the NixOS
flake, then rebuilds book3 - but only when the machine is idle and inside a
window the usage history says is normally quiet. `bin/usage-profile` is the
sensor and the model behind that decision.

## What "in use" means

The sensor reads the evdev input devices (`/dev/input/event*`). The user is
in the `input` group, so no root is needed. Only the event *count* is
stored; key codes, pointer positions and window titles are discarded.

Each five-minute bucket records whether any keyboard or pointer event
arrived. Samples build an hourly profile, weekday and weekend kept apart,
because a workday and a Sunday do not look alike. A bucket is **quiet** when
at most 25% of its samples saw input and it has at least six samples; a group
needs three days of evidence before its windows are trusted. The gate then
allows an update when:

1. no input arrived during the probe (two seconds),
2. the last activity is at least 10 minutes old inside a learned quiet
   window (20 minutes while the history is still thin),
3. no other `nixos-rebuild`, `nix flake update` or devbox update is running,
4. no application holds an idle inhibitor (a video, a call),
5. the sensor is fresh - a dead `watch` must not look like an empty chair.

Until three days of samples exist, the fallback is idle-only: 20 minutes
without input. The policy becomes stricter, never looser, as history grows.

## Install

`watch` is a systemd user service so sampling continues when OpenCode is
closed:

```bash
devbox global run usage-profile -- install-service
systemctl --user status devbox-usage-watch.service
devbox global run usage-profile -- report
```

The state lives in `~/.local/state/devbox-usage`:

| File | Contents |
|---|---|
| `state.json` | last activity, last sample, source, interval |
| `samples.jsonl` | one record per five-minute bucket, 120 days kept |
| `profile.json` | hourly rates and quiet windows, regenerated on every sample |
| `updates.jsonl` | one record per update attempt |
| `update-state.json` | the phase of the last attempt, read by the automation |
| `logs/` | full output of each run |

Without the service, `devbox global run usage-profile -- sample` takes one
three-second observation and records it; the automation calls it as a
fallback, and refuses to update when the state is stale.

## Running it by hand

```bash
devbox global run usage-profile -- status          # idle, source, learned window
devbox global run usage-profile -- safe            # exit 0 = allowed now
devbox global run usage-profile -- report          # the learned profile
devbox global run system-update --check            # phase + usage, JSON
devbox global run system-update --dry-run --force  # print the plan, change nothing
devbox global run system-update --force            # run now
```

`system-update` phases: `running` -> `updated` (changes committed),
`noop` (nothing to do), `deferred` (idle gate or cooldown),
`rebuild-deferred` (the flake was committed, the user came back before the
rebuild), `needs-sudo` (the NOPASSWD rule is not active yet), or `failed`.

## What a run does

**devbox-global**

```bash
devbox global update
devbox global run update-flake -- -a
devbox global run config-sync -- --reverse --sync
bin/refresh-detection --changed   # fixture + expected.tsv for the bumped flakes
bash tests/run-checks.sh
git add -- <the files the sync changed>
git commit -m "chore(update): refresh global packages and flakes"
```

**nix-config**

```bash
nix flake update
git add flake.lock && git commit -m "chore(flake): update inputs"
sudo -n nix-env -p /nix/var/nix/profiles/system --delete-generations +1
sudo -n nixos-rebuild switch --flake .#book3
```

A flake bump changes the installed version that the offline detection
contract records. `bin/refresh-detection --changed` refreshes the affected
fixture from GitHub, rewrites the `expected.tsv` row and verifies the result
with `oracle.py` and the detection test, so a legitimate bump commits with
its contract. A detection regression still fails: the oracle recomputes the
latest version from the fixture independently of `update-flake`.

Each repo gets its own commit, and only the files the update touched are
staged. A repo with uncommitted tracked changes is skipped, never
overwritten; a failed check leaves the tree dirty and nothing committed.
The rebuild is re-gated: if input arrives while the packages download, the
flake stays committed and the rebuild is left for the next quiet window.

`nixos/hosts/book3/default.nix` carries the narrow NOPASSWD rule that makes
the last two commands work unattended, scoped to those exact commands. It
takes effect after one manual rebuild.

## The OpenCode automation

The automation is named **idle system update** and runs every five minutes.
A run:

1. calls `usage-profile sample` (a no-op when the service is running),
2. calls `system-update --detach --json`, which starts a background run only
   if the gate, the cooldown and the lock all allow it,
3. calls `system-update --check` and, when the phase is `updated`,
   `rebuild-deferred`, `needs-sudo` or `failed` for a run it has not reviewed
   yet, sends a prompt to the session that created it asking for the `retro`
   pass: run the skill, fix what it finds, and commit each fix separately.

A successful run has a 12-hour cooldown; a failed or sudo-blocked one retries
after an hour. Both are overridable with `--force`.

## Failure recipes

| Symptom | Fix |
|---|---|
| `safe` says `sensor-stale` | start the service: `devbox global run usage-profile -- install-service` |
| `safe` says `no-sensor` | the user is not in the `input` group; add it in the NixOS config |
| `safe` says `outside-quiet-window` | correct behaviour; wait, or use `--force` |
| phase `needs-sudo` | rebuild once by hand so the sudoers rule lands |
| phase `failed` | read the log named in the result (the detail names the stage); rerun `system-update --force` |
| detail says `detection contract refresh failed` | run `bin/refresh-detection --changed` by hand and read its output |
| a repo is skipped as dirty | commit or stash the tracked change; the automation will not touch it |
| profile looks wrong | `usage-profile report`; delete the state directory to start over |
