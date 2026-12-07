# Unattended updates during idle windows

`bin/system-update` refreshes the devbox global profile and the NixOS flake,
then rebuilds book3 - but only when the machine is idle inside a window
`bin/usage-profile` learned from the usage history.

## Commands

```bash
devbox global run usage-profile -- status          # idle, source, learned window
devbox global run usage-profile -- safe            # exit 0 = allowed now
devbox global run usage-profile -- report          # the learned profile
devbox global run system-update --check            # phase + usage, JSON
devbox global run system-update --dry-run --force  # print the plan, change nothing
devbox global run system-update --force            # run now
```

`system-update --check` prints the current phase; `--help` lists the
options. The gate allows a run when no input arrived during the two-second
probe, the last activity is at least 10 minutes old inside a learned quiet
window (20 minutes while history is thin), no other rebuild or update is
running, no application holds an idle inhibitor, and the sensor is fresh.
Until three days of samples exist the fallback is idle-only. The policy gets
stricter, never looser, as history grows.

## Install the sensor

`watch` is a systemd user service, so sampling continues when OpenCode is
closed:

```bash
devbox global run usage-profile -- install-service
systemctl --user status devbox-usage-watch.service
```

Without the service, `devbox global run usage-profile -- sample` takes one
three-second observation and records it; the automation calls it as a
fallback, and refuses to update when the state is stale.

## State

`~/.local/state/devbox-usage/`:

| File | Contents |
|---|---|
| `state.json` | last activity, last sample, source, interval |
| `samples.jsonl` | one record per five-minute bucket, 120 days kept |
| `profile.json` | hourly rates and quiet windows, regenerated on every sample |
| `updates.jsonl` | one record per update attempt |
| `update-state.json` | the phase of the last attempt, read by the automation |
| `logs/` | full output of each run |

## Failure recipes

| Symptom | Fix |
|---|---|
| `safe` says `sensor-stale` | start the service: `devbox global run usage-profile -- install-service` |
| `safe` says `no-sensor` | the user is not in the `input` group; add it in the NixOS config |
| `safe` says `outside-quiet-window` | correct behaviour; wait, or use `--force` |
| phase `needs-sudo` | rebuild once by hand so the sudoers rule lands |
| phase `failed` | read the log named in the result; rerun `system-update --force` |
| detail says `detection contract refresh failed` | run `bin/refresh-detection --changed` by hand and read its output |
| a repo is skipped as dirty | commit or stash the tracked change; the automation will not touch it |
| profile looks wrong | `usage-profile report`; delete the state directory to start over |
