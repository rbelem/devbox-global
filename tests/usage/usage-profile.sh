#!/usr/bin/env bash
# Offline tests for bin/usage-profile.
#
# The sensor is not touched: --now and --events drive the clock and the input
# count, so every case is deterministic. The synthetic history is three
# weekdays with input from 09:00 to 16:59 and nothing overnight, which must
# learn 00:00-08:59 as a quiet window and refuse to update at 10:00.
#
# Usage: tests/usage/usage-profile.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
UP="$REPO/bin/usage-profile"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/usage-profile.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
STATE="$WORK/state"

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

epoch() {
    python3 -c 'import datetime as dt, sys; print(int(dt.datetime.fromisoformat(sys.argv[1]).timestamp()))' "$1"
}

json_check() {
    local name="$1" file="$2" expr="$3"
    if python3 -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if ($expr) else 1)" "$file"; then
        ok "$name"
    else
        bad "$name"
        sed 's/^/     /' "$file" >&2
    fi
}

# -- history: three weekdays, active 09:00-16:59 --------------------------
python3 - "$STATE/samples.jsonl" <<'PY'
import datetime as dt
import json
import pathlib
import sys
path = pathlib.Path(sys.argv[1])
path.parent.mkdir(parents=True, exist_ok=True)
with path.open("w", encoding="utf-8") as fh:
    for day in (dt.date(2026, 11, 30), dt.date(2026, 12, 1), dt.date(2026, 12, 2)):
        for hour in range(24):
            for minute in range(0, 60, 5):
                when = dt.datetime.combine(day, dt.time(hour, minute))
                active = 9 <= hour < 17
                fh.write(json.dumps({"epoch": int(when.timestamp()), "active": active,
                                     "events": 3 if active else 0, "source": "evdev",
                                     "load1": 0.1}) + "\n")
PY

"$UP" --state-dir "$STATE" --now "$(epoch 2026-12-02T12:00:00)" learn >/dev/null
"$UP" --state-dir "$STATE" --now "$(epoch 2026-12-02T12:00:00)" report --json >"$WORK/profile.json"
json_check "learns the weekday" "$WORK/profile.json" "d['learned']['weekday'] is True"
json_check "learns 17:00-09:00 as quiet" "$WORK/profile.json" "d['quiet_windows']['weekday'][0]['start'] == 17 and d['quiet_windows']['weekday'][0]['end'] == 9"
json_check "quiet window is confident" "$WORK/profile.json" "d['quiet_windows']['weekday'][0]['confidence'] >= 0.99"
json_check "counts three days" "$WORK/profile.json" "d['groups']['weekday']['days'] == 3"

# -- a quiet-window night is safe -----------------------------------------
"$UP" --state-dir "$STATE" --now "$(epoch 2026-12-02T02:00:00)" sample --events 5 --json >/dev/null
"$UP" --state-dir "$STATE" --now "$(epoch 2026-12-02T03:00:00)" sample --events 0 --json >/dev/null
"$UP" --state-dir "$STATE" --now "$(epoch 2026-12-02T03:00:00)" safe --events 0 --no-probe --ignore-busy --ignore-inhibitors --quiet-idle-min 10 --json >"$WORK/safe-quiet.json" || true
json_check "quiet window + long idle is safe" "$WORK/safe-quiet.json" "d['safe'] is True and d['quiet_window']['group'] == 'weekday'"
json_check "idle is measured from the last input" "$WORK/safe-quiet.json" "d['idle_seconds'] == 3600"

# -- daytime is not safe, even after eight idle hours ---------------------
"$UP" --state-dir "$STATE" --now "$(epoch 2026-12-02T10:00:00)" sample --events 0 --json >/dev/null
"$UP" --state-dir "$STATE" --now "$(epoch 2026-12-02T10:00:00)" safe --events 0 --no-probe --ignore-busy --ignore-inhibitors --json >"$WORK/safe-day.json" || true
json_check "active hour is refused" "$WORK/safe-day.json" "d['safe'] is False and 'outside-quiet-window' in d['reasons']"

# -- input now always wins ------------------------------------------------
"$UP" --state-dir "$STATE" --now "$(epoch 2026-12-02T03:10:00)" safe --events 4 --no-probe --ignore-busy --ignore-inhibitors --json >"$WORK/safe-input.json" || true
json_check "input right now is refused" "$WORK/safe-input.json" "d['safe'] is False and 'input-now' in d['reasons']"

# -- a dead sensor must not be mistaken for an idle person ----------------
mkdir -p "$WORK/stale"
"$UP" --state-dir "$WORK/stale" --now "$(epoch 2026-12-02T03:00:00)" sample --events 0 --json >/dev/null
"$UP" --state-dir "$WORK/stale" --now "$(epoch 2026-12-02T03:30:00)" safe --events 0 --no-probe --ignore-busy --ignore-inhibitors --json >"$WORK/safe-stale.json" || true
json_check "stale samples are refused" "$WORK/safe-stale.json" "d['safe'] is False and 'sensor-stale' in d['reasons']"

# -- with too little history, idle alone is the gate ----------------------
mkdir -p "$WORK/thin"
python3 - "$WORK/thin/samples.jsonl" <<'PY'
import datetime as dt
import json
import pathlib
import sys
path = pathlib.Path(sys.argv[1])
with path.open("w", encoding="utf-8") as fh:
    for minute in range(0, 60, 5):
        when = dt.datetime(2026, 12, 2, 1, minute)
        fh.write(json.dumps({"epoch": int(when.timestamp()), "active": False,
                             "events": 0, "source": "evdev"}) + "\n")
PY
"$UP" --state-dir "$WORK/thin" --now "$(epoch 2026-12-02T01:00:00)" sample --events 5 --json >/dev/null
"$UP" --state-dir "$WORK/thin" --now "$(epoch 2026-12-02T02:00:00)" sample --events 0 --json >/dev/null
"$UP" --state-dir "$WORK/thin" --now "$(epoch 2026-12-02T02:00:00)" safe --events 0 --no-probe --ignore-busy --ignore-inhibitors --idle-min 20 --json >"$WORK/safe-thin.json" || true
json_check "thin history falls back to idle-only" "$WORK/safe-thin.json" "d['learned'] is False and d['safe'] is True"
"$UP" --state-dir "$WORK/thin" --now "$(epoch 2026-12-02T01:30:00)" status --json >"$WORK/status-thin.json"
json_check "status keeps a thin window untrusted" "$WORK/status-thin.json" "d['learned'] is False and d['quiet_window'] is None and d['candidate_window'] is not None"

# -- busy detection ignores probes that only quote an updater name --------
# quickshell polls pgrep with a nixos-rebuild regex; that process is a probe,
# not an update, and must not make the unattended update gate unsafe.
bash -c 'exec -a pgrep python3 -c "import time; time.sleep(30)" nixos-rebuild' &
probe_pid=$!
sleep 0.2
"$UP" --state-dir "$STATE" --now "$(epoch 2026-12-02T03:00:00)" safe --events 0 --no-probe --ignore-inhibitors --quiet-idle-min 10 --json >"$WORK/safe-probe.json" || true
kill "$probe_pid" 2>/dev/null || true
wait "$probe_pid" 2>/dev/null || true
json_check "a pgrep probe does not look like an update running" "$WORK/safe-probe.json" "d['safe'] is True and d['busy'] == []"

# An actual updater process still blocks the gate.
bash -c 'exec -a nixos-rebuild python3 -c "import time; time.sleep(30)"' &
updater_pid=$!
sleep 0.2
"$UP" --state-dir "$STATE" --now "$(epoch 2026-12-02T03:00:00)" safe --events 0 --no-probe --ignore-inhibitors --quiet-idle-min 10 --json >"$WORK/safe-updater.json" || true
kill "$updater_pid" 2>/dev/null || true
wait "$updater_pid" 2>/dev/null || true
json_check "an actual updater process still blocks the gate" "$WORK/safe-updater.json" "d['safe'] is False and 'update-running' in d['reasons'] and any('nixos-rebuild' in x for x in d['busy'])"

# Ancestors deeper than four levels (commit hooks, nested shell wrappers)
# are still our own callers, even when their argv quotes an updater name.
python3 - "$UP" "$STATE" "$(epoch 2026-12-02T03:00:00)" "$WORK/safe-deep.json" <<'PY'
import subprocess, sys
up, state, now, out = sys.argv[1:5]
cmd = [up, "--state-dir", state, "--now", now, "safe", "--events", "0",
       "--no-probe", "--ignore-inhibitors", "--quiet-idle-min", "10", "--json"]
for _ in range(5):
    cmd = ["bash", "-c", 'exec "$@"', "nixos-rebuild-wrapper", *cmd]
proc = subprocess.run(cmd, capture_output=True, text=True)
open(out, "w").write(proc.stdout)
PY
json_check "deep ancestor command lines do not block the gate" "$WORK/safe-deep.json" "d['safe'] is True and d['busy'] == []"

# -- report is readable ---------------------------------------------------
"$UP" --state-dir "$STATE" --now "$(epoch 2026-12-02T12:00:00)" report >"$WORK/report.txt"
if grep -q "quiet 17:00-09:00" "$WORK/report.txt"; then
    ok "report prints the quiet window"
else
    bad "report prints the quiet window"
    sed 's/^/     /' "$WORK/report.txt" >&2
fi

if (( failures > 0 )); then
    printf '%d usage-profile test(s) failed\n' "$failures" >&2
    exit 1
fi
printf 'all usage-profile tests passed\n'
