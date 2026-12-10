#!/usr/bin/env bash
# The 90-devbox.sh fragment must remove the devbox shell flag that a terminal
# inherits from `devbox global run/shell` -- otherwise `devbox shell` refuses to
# start in every project with "You are already in an active devbox shell".
#
# The fragment is sourced by non-interactive shells too (and by this test), so
# the scrub function has to be defined before the interactive-only guard and has
# to leave everything else alone: a project shell keeps its flag, a shell with no
# flag is a no-op, and the global profile is still sourced exactly once.
#
# No `devbox` call here: the test sources the fragment, so the guard bails out
# before the completion and shellenv lines, and calls the function directly.
#
# Usage: tests/setup-devbox-scrub.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
S="$REPO/bin/setup-devbox"

# A PATH that is not a real directory: the fragment must pass it through untouched.
PATH_SENTINEL=/scrub/sentinel/bin

WORK="$(mktemp -d "${TMPDIR:-/tmp}/setup-devbox-scrub.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

check() { # name command...
    local name="$1"
    shift
    if "$@"; then ok "$name"; else bad "$name"; fi
}

home() { # name
    mkdir -p "$WORK/$1"
    printf '%s\n' "$WORK/$1"
}

run_setup() { # home
    env HOME="$1" bash "$S"
}

frag() { # home: the fragment setup-devbox writes
    printf '%s/.bashrc.d/90-devbox.sh' "$1"
}

global_root() { # home: the global devbox dir that fragment scrubs
    printf '%s/.local/share/devbox/global/default' "$1"
}

applies_global() { # home: the fragment does both halves of the global env
    local f
    f="$(frag "$1")"
    grep -qF 'devbox completion bash' "$f" && grep -qF 'devbox global shellenv --init-hook' "$f"
}

calls_after_guard() { # file: the scrub call sits between the guard and the devbox lines
    # Without the call the fragment defines the function, returns on the guard
    # and never scrubs, so an interactive shell inherits the leak after all. A
    # call above the guard would scrub in every non-interactive shell, and one
    # below the devbox lines would run after `devbox global shellenv` fails.
    local g c completion shellenv
    g="$(grep -nF '[ ! -t 0 ] || [ -z "$PS1" ] && return' "$1" | head -1 | cut -d: -f1)"
    c="$(grep -nxF '_devbox_scrub_global_leak' "$1" | head -1 | cut -d: -f1)"
    completion="$(grep -nxF 'source <(devbox completion bash)' "$1" | head -1 | cut -d: -f1)"
    shellenv="$(grep -nxF 'eval "$(devbox global shellenv --init-hook)"' "$1" | head -1 | cut -d: -f1)"
    [ -n "$g" ] && [ -n "$c" ] && [ -n "$completion" ] && [ -n "$shellenv" ] &&
        [ "$c" -gt "$g" ] && [ "$c" -lt "$completion" ] && [ "$c" -lt "$shellenv" ]
}

silent_noop() { # stdout stderr expected-state
    test "$1" = "$3" && test ! -s "$2"
}

state() { # home call|source [VAR=value...] -> the env ids left behind
    # Ambient devbox, XDG, virtualenv, config and PATH vars are cleared so the
    # fragment derives the global dir from the test's HOME, and so a scrub that
    # reaches for the Python, config or PATH vars shows up instead of inheriting
    # them. "$BASH" is absolute so the sentinel PATH needs no lookup.
    local h="$1" mode="$2"
    shift 2

    env -u DEVBOX_SHELL_ENABLED -u DEVBOX_WD -u DEVBOX_PROJECT_ROOT -u XDG_DATA_HOME \
        -u VIRTUAL_ENV -u PYTHONPATH -u DEVBOX_CONFIG_DIR -u PATH \
        HOME="$h" DEVBOX_CONFIG_DIR="$h/devbox.cfg" PATH="$PATH_SENTINEL" "$@" \
        "$BASH" -c '
            source "$1" < /dev/null
            rc=0
            if [ "$2" = call ]; then
                _devbox_scrub_global_leak
                rc=$?
            fi
            printf "flag=%s wd=%s rc=%s root=%s venv=%s py=%s cfg=%s path=%s\n" \
                "${DEVBOX_SHELL_ENABLED-unset}" "${DEVBOX_WD-unset}" "$rc" \
                "${DEVBOX_PROJECT_ROOT-unset}" "${VIRTUAL_ENV-unset}" \
                "${PYTHONPATH-unset}" "${DEVBOX_CONFIG_DIR-unset}" "${PATH-unset}"
        ' _ "$(frag "$h")" "$mode"
}

# --- a: run_setup writes the fragment, which defines the scrub function ----
h="$(home fresh)"
printf 'export EDITOR=vim\n' > "$h/.bashrc"
run_setup "$h" > /dev/null
check "a: run_setup writes 90-devbox.sh defining _devbox_scrub_global_leak" \
    grep -qF '_devbox_scrub_global_leak' "$(frag "$h")"
check "a: the fragment calls the scrub function after the guard" \
    calls_after_guard "$(frag "$h")"

# --- b: a leaked global environment is scrubbed, and nothing else ---------
out="$(state "$h" call \
    DEVBOX_SHELL_ENABLED=1 DEVBOX_PROJECT_ROOT="$(global_root "$h")" DEVBOX_WD=/home/rodrigo \
    VIRTUAL_ENV="$h/venv" PYTHONPATH="$h/py")"
check "b: the leaked flag and workdir go, the project env stays" \
    grep -qxF "flag=unset wd=unset rc=0 root=$(global_root "$h") venv=$h/venv py=$h/py cfg=$h/devbox.cfg path=$PATH_SENTINEL" <<< "$out"

# --- b: the global dir may be derived from XDG_DATA_HOME ------------------
out="$(state "$h" call XDG_DATA_HOME="$h/xdg/share" \
    DEVBOX_SHELL_ENABLED=1 DEVBOX_PROJECT_ROOT="$h/xdg/share/devbox/global/default")"
check "b: a global dir under XDG_DATA_HOME is scrubbed too" \
    grep -qxF "flag=unset wd=unset rc=0 root=$h/xdg/share/devbox/global/default venv=unset py=unset cfg=$h/devbox.cfg path=$PATH_SENTINEL" <<< "$out"

# --- c: a project shell keeps its flag ------------------------------------
out="$(state "$h" call \
    DEVBOX_SHELL_ENABLED=1 DEVBOX_PROJECT_ROOT=/some/project DEVBOX_WD=/some/project)"
check "c: a project shell is preserved" \
    grep -qxF "flag=1 wd=/some/project rc=0 root=/some/project venv=unset py=unset cfg=$h/devbox.cfg path=$PATH_SENTINEL" <<< "$out"

# --- d: no flag at all is a no-op -----------------------------------------
out="$(state "$h" call 2> "$WORK/noop.err")"
check "d: no DEVBOX_SHELL_ENABLED is a silent no-op" \
    silent_noop "$out" "$WORK/noop.err" \
    "flag=unset wd=unset rc=0 root=unset venv=unset py=unset cfg=$h/devbox.cfg path=$PATH_SENTINEL"

# --- e: a non-interactive shell only sources, it does not scrub -----------
out="$(state "$h" source \
    DEVBOX_SHELL_ENABLED=1 DEVBOX_PROJECT_ROOT="$(global_root "$h")")"
check "e: sourcing alone leaves the flag set (guard returns first)" \
    grep -qxF "flag=1 wd=unset rc=0 root=$(global_root "$h") venv=unset py=unset cfg=$h/devbox.cfg path=$PATH_SENTINEL" <<< "$out"

# --- f: a stray shellenv line in ~/.bashrc is reported, never removed -----
h="$(home stray)"
printf 'eval "$(devbox global shellenv --init-hook)"\n' > "$h/.bashrc"
err="$(run_setup "$h" 2>&1 > /dev/null)"
check "f: a stray shellenv line in ~/.bashrc is reported on stderr" \
    grep -qF 'devbox global shellenv' <<< "$err"
check "f: the stray line is reported, not removed" \
    grep -qxF 'eval "$(devbox global shellenv --init-hook)"' "$h/.bashrc"

# --- g: a second run rewrites the fragment identically --------------------
h="$(home idempotent)"
: > "$h/.bashrc"
run_setup "$h" > /dev/null 2>&1
cp "$(frag "$h")" "$WORK/fragment.once"
run_setup "$h" > /dev/null 2>&1
check "g: a second run leaves the fragment byte for byte" \
    cmp -s "$WORK/fragment.once" "$(frag "$h")"

# --- h: the global profile and completion are still applied --------------
check "h: the fragment still applies the completion and the global shellenv" \
    applies_global "$h"

if [ "$failures" -ne 0 ]; then
    printf '\n%d checks failed\n' "$failures" >&2
    exit 1
fi
printf '\nOK: the fragment scrubs a leaked global flag and leaves everything else alone\n'