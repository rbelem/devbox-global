#!/usr/bin/env bash
# bin/setup-devbox-bashrc must leave exactly one sourcing loop in ~/.bashrc.
#
# Two copies source every fragment twice; a missing one means nothing in
# ~/.bashrc.d is loaded at all. A fragment whose top level runs `exit` also ends
# the interactive shell, which closes the terminal the moment it opens, so that
# line is reported instead of passing silently.
#
# Usage: tests/setup-devbox-bashrc.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
S="$REPO/bin/setup-devbox-bashrc"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/setup-devbox-bashrc.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

check() { # name command...
    local name="$1"
    shift
    if "$@"; then ok "$name"; else bad "$name"; fi
}

loops() { # file: how many copies of the sourcing loop it holds
    grep -cxF 'if [ -d ~/.bashrc.d ]; then' "$1"
}

home() { # name
    mkdir -p "$WORK/$1"
    printf '%s\n' "$WORK/$1"
}

run_setup() { # home
    env HOME="$1" bash "$S"
}

# --- a fresh ~/.bashrc ----------------------------------------------------
h="$(home fresh)"
printf 'export EDITOR=vim\n' > "$h/.bashrc"
run_setup "$h" > /dev/null
check "a fresh ~/.bashrc gets the loop" test "$(loops "$h/.bashrc")" -eq 1
check "the block is delimited" grep -qxF '# >>> devbox-global: ~/.bashrc.d >>>' "$h/.bashrc"
check "the user's own line survives" grep -qxF 'export EDITOR=vim' "$h/.bashrc"
check "~/.bashrc.d is created" test -d "$h/.bashrc.d"

cp "$h/.bashrc" "$WORK/fresh.once"
run_setup "$h" > /dev/null
check "a second run changes nothing" cmp -s "$WORK/fresh.once" "$h/.bashrc"
check "a second run adds no copy" test "$(loops "$h/.bashrc")" -eq 1

# --- a loop an older run wrote, before the markers existed ----------------
h="$(home legacy)"
cat > "$h/.bashrc" <<'RC'
export EDITOR=vim

# User specific aliases and functions
if [ -d ~/.bashrc.d ]; then
  for rc in ~/.bashrc.d/*; do
    if [ -f "$rc" ]; then
      . "$rc"
    fi
  done
fi

unset rc
RC
cp "$h/.bashrc" "$WORK/legacy.before"
run_setup "$h" > /dev/null
check "an unmarked loop is not duplicated" test "$(loops "$h/.bashrc")" -eq 1
check "an unmarked loop is left byte for byte" cmp -s "$WORK/legacy.before" "$h/.bashrc"

# --- a loop the person commented out --------------------------------------
h="$(home commented)"
printf 'export EDITOR=vim\n#if [ -d ~/.bashrc.d ]; then\n#fi\n' > "$h/.bashrc"
run_setup "$h" > /dev/null
check "a commented-out loop does not block the install" test "$(loops "$h/.bashrc")" -eq 1
check "the commented-out lines are left alone" grep -qxF '#if [ -d ~/.bashrc.d ]; then' "$h/.bashrc"

# --- a fragment that ends the shell ---------------------------------------
h="$(home exit-fragment)"
: > "$h/.bashrc"
mkdir -p "$h/.bashrc.d"
printf 'export FOO=1\nexit 0\n' > "$h/.bashrc.d/90-stale.sh"
err="$(run_setup "$h" 2>&1 > /dev/null)"
check "an exit in a fragment is reported with its line" grep -q '90-stale.sh:2' <<< "$err"

# --- a fragment that bails out correctly ----------------------------------
h="$(home return-fragment)"
mkdir -p "$h/.bashrc.d"
printf 'export FOO=1\nreturn 0\n' > "$h/.bashrc.d/90-devbox.sh"
err="$(run_setup "$h" 2>&1 > /dev/null)"
check "a fragment that returns is not reported" test -z "$err"

# --- an exit that only ends a subshell ------------------------------------
h="$(home subshell-fragment)"
mkdir -p "$h/.bashrc.d"
printf 'if true; then\n    ( exit 1 )\nfi\n' > "$h/.bashrc.d/90-sub.sh"
err="$(run_setup "$h" 2>&1 > /dev/null)"
check "an indented exit in a subshell is not reported" test -z "$err"

if [ "$failures" -ne 0 ]; then
    printf '\n%d checks failed\n' "$failures" >&2
    exit 1
fi
printf '\nOK: the sourcing loop lands once, and an exit in a fragment is reported\n'
