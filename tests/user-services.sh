#!/usr/bin/env bash
# Offline tests for bin/setup-user-services.
#
# The generated unit is the product: a wrong ExecStart starts something else,
# or nothing at all. --print, --dry-run and --no-systemctl touch neither
# systemctl nor the real unit directory, and devbox is faked on PATH, so every
# case runs with no user manager and no installed daemons.
#
# Usage: tests/user-services.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
S="$REPO/bin/setup-user-services"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/user-services.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# The unit rewrites paths under $HOME to %h. On runners whose TMPDIR lives
# under the real HOME that rewrite would hit $WORK and break the path checks
# below, so give the script a HOME that does not contain it.
HOME="$WORK/home"
export HOME

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures="$((failures + 1))"; }

contains() { # name file pattern
    if grep -qF -- "$3" "$2"; then ok "$1"; else bad "$1"; fi
}

# The only devbox call made while generating the unit is 'devbox global path'.
mkdir -p "$WORK/bin" "$WORK/global/bin"
cat > "$WORK/bin/devbox" <<EOF
#!/bin/sh
case "\$*" in
    "global path") printf '%s\n' "$WORK/global" ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$WORK/bin/devbox"
export PATH="$WORK/bin:$PATH"
export XDG_CONFIG_HOME="$WORK/xdg"

# --- what the unit says ---------------------------------------------------
if bash "$S" --print > "$WORK/unit.txt" 2> "$WORK/print.err"; then
    ok "print exits 0"
else
    bad "print exits 0"
    cat "$WORK/print.err" >&2
fi

contains "the supervisor unit is generated" "$WORK/unit.txt" "Description=Devbox global services"
contains "the supervisor is the devbox launcher" "$WORK/unit.txt" "exec $WORK/bin/devbox global services up -p 39621 --pcflags \"-t=false\""
contains "the unit documents the global config" "$WORK/unit.txt" "Documentation=file:$WORK/global/process-compose.yml"
contains "the secrets cache comes from the global profile" "$WORK/unit.txt" ". $WORK/global/bin/secrets-cache; exec "
contains "a crashed supervisor is restarted" "$WORK/unit.txt" "Restart=on-failure"
contains "the supervisor is stopped before its children" "$WORK/unit.txt" "KillMode=mixed"
contains "the unit starts at login" "$WORK/unit.txt" "WantedBy=default.target"

if [ "$(grep -c 'Description=' "$WORK/unit.txt")" -eq 1 ]; then
    ok "one unit, not one per daemon"
else
    bad "one unit, not one per daemon"
fi

if grep -qF 'opencode' "$WORK/unit.txt"; then
    bad "the opencode unit is gone"
else
    ok "the opencode unit is gone"
fi

if [ ! -e "$WORK/xdg" ]; then
    ok "print writes nothing"
else
    bad "print writes nothing"
fi

# --- dry run writes nothing ----------------------------------------------
bash "$S" --dry-run --no-systemctl --unit-dir "$WORK/units-dry" > "$WORK/dry.txt" 2>&1
if [ ! -e "$WORK/units-dry" ]; then
    ok "dry run writes no unit directory"
else
    bad "dry run writes no unit directory"
fi
contains "dry run names the unit it would write" "$WORK/dry.txt" "would write process-compose.service"

# --- install is idempotent, and retires the old opencode unit ------------
mkdir -p "$WORK/units"
printf '[Unit]\nDescription=OpenCode background service\n' > "$WORK/units/opencode.service"
bash "$S" --no-systemctl --unit-dir "$WORK/units" > "$WORK/install.txt" 2>&1
if [ -f "$WORK/units/process-compose.service" ] && [ ! -f "$WORK/units/opencode.service" ]; then
    ok "install writes the supervisor and retires the opencode unit"
else
    bad "install writes the supervisor and retires the opencode unit"
fi
contains "install says the old unit was retired" "$WORK/install.txt" "retired    opencode.service"

cp "$WORK/units/process-compose.service" "$WORK/before.service"
bash "$S" --no-systemctl --unit-dir "$WORK/units" > "$WORK/again.txt" 2>&1
contains "a second install leaves the unit alone" "$WORK/again.txt" "unchanged  process-compose.service"
if cmp -s "$WORK/before.service" "$WORK/units/process-compose.service"; then
    ok "a second install does not rewrite the unit"
else
    bad "a second install does not rewrite the unit"
fi

# --- a dry run only says what it would retire ----------------------------
printf '[Unit]\nDescription=OpenCode background service\n' > "$WORK/units/opencode.service"
bash "$S" --dry-run --no-systemctl --unit-dir "$WORK/units" > "$WORK/dry-legacy.txt" 2>&1
contains "dry run would retire the old unit" "$WORK/dry-legacy.txt" "would retire opencode.service"
if [ -f "$WORK/units/opencode.service" ]; then
    ok "dry run does not retire the old unit"
else
    bad "dry run does not retire the old unit"
fi

# --- argument handling ----------------------------------------------------
if bash "$S" --nope > /dev/null 2>&1; then
    bad "an unknown option is refused"
else
    ok "an unknown option is refused"
fi

if bash "$S" --help | grep -q '^[[:space:]]*install'; then
    ok "help lists the actions"
else
    bad "help lists the actions"
fi

[ "$failures" -eq 0 ]
