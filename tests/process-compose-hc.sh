#!/usr/bin/env bash
# Offline checks for the `hc` service in process-compose.yml.
#
# The devbox services environment carries DEVBOX_SHELL_ENABLED=1 (and a stale
# DEVBOX_WD) on every process it starts, so a herdr-core started there hands
# the flag to every terminal it spawns and `devbox shell` refuses to start in
# every project. process-compose `environment:` can only set, never unset, so
# the scrub has to live in the command itself. And `herdr-core serve` exits 0
# when a core is already running (herdr's own transient unit still owns the
# socket on first boot), so the restart policy must be on_failure, not always.
#
# Usage: tests/process-compose-hc.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
SPEC="$REPO/process-compose.yml"

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

# The hc block: hc is the last process, so its block runs from the `  hc:`
# key to the end of the file.
block="$(sed -n '/^  hc:$/,$p' "$SPEC")"

[ -n "$block" ] && ok "the hc process is present" || bad "the hc process is present"

# The command scrubs the inherited flag and the stale workdir itself.
echo "$block" | grep -qF "env -u DEVBOX_SHELL_ENABLED -u DEVBOX_WD herdr-core serve" \
    && ok "the command scrubs DEVBOX_SHELL_ENABLED and DEVBOX_WD" \
    || bad "the command scrubs DEVBOX_SHELL_ENABLED and DEVBOX_WD"

# The command has no $ for process-compose to expand.
if echo "$block" | grep -E 'sh -c .*\$' >/dev/null; then
    bad "the command has no unescaped dollar"
else
    ok "the command has no unescaped dollar"
fi

# SHELL is kept: it is the login shell hc spawns new terminals with.
echo "$block" | grep -qF 'SHELL=/run/current-system/sw/bin/bash' \
    && ok "the command keeps SHELL as the login shell" \
    || bad "the command keeps SHELL as the login shell"

# Restart policy: on_failure (a clean exit 0 is success), never always.
echo "$block" | grep -qF 'restart: "on_failure"' \
    && ok "the restart policy is on_failure" \
    || bad "the restart policy is on_failure"
if echo "$block" | grep -qF 'restart: "always"'; then
    bad "the restart policy is not always"
else
    ok "the restart policy is not always"
fi

# Every herdr-core launch in the whole spec must scrub the flag, so a second
# service cannot reintroduce the leak. The rationale comments name the binary
# without launching it, so they are not launches.
if sed -e '/^[[:space:]]*#/d' "$SPEC" \
    | grep 'herdr-core serve' | grep -qv 'env -u DEVBOX_SHELL_ENABLED -u DEVBOX_WD'; then
    bad "every herdr-core launch scrubs the devbox flag"
else
    ok "every herdr-core launch scrubs the devbox flag"
fi

[ "$failures" -eq 0 ]