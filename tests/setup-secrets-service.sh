#!/usr/bin/env bash
# bin/setup-secrets-service must hand org.freedesktop.secrets to the desktop's
# own provider: a KDE daemon through a user override, gnome-keyring through the
# system service file with no user override at all.
#
# A user override in ~/.local/share/dbus-1/services shadows the system service
# file, so a stale one written for KDE breaks every secret-tool/libsecret lookup
# on omarchy/nixarchy/GNOME. Each case drives the script with a throwaway HOME
# and a PATH the test controls, so the real ~/.local/share is never read or
# written and no ambient daemon can decide the outcome.
#
# Usage: tests/setup-secrets-service.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
S="$REPO/bin/setup-secrets-service"
ALIAS="$REPO/bin/setup-kde-secrets-service"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/setup-secrets-service.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

check() { # name command...
    local name="$1"
    shift
    if "$@"; then ok "$name"; else bad "$name"; fi
}

lacks() { # pattern file: the literal never appears
    ! grep -qF "$1" "$2"
}

home() { # name: a fresh fake HOME
    mkdir -p "$WORK/$1"
    printf '%s\n' "$WORK/$1"
}

frag() { # home: the user override the KDE branch writes
    printf '%s/.local/share/dbus-1/services/org.freedesktop.secrets.service' "$1"
}

stale() { # home: the override an older run wrote for KDE
    mkdir -p "$(dirname "$(frag "$1")")"
    cat > "$(frag "$1")" <<'SVC'
[D-BUS Service]
Name=org.freedesktop.secrets
Exec=/usr/bin/kwalletd5
SVC
}

# The utilities the script may call. No daemon and no bus client is among them:
# a case adds exactly the provider and the data dirs it means the script to
# find, so the host's own PATH cannot change the result.
TOOLS="$WORK/tools"
mkdir -p "$TOOLS"
for tool in cat cut dirname basename env grep head mkdir readlink rm sed sort timeout tr; do
    path="$(command -v "$tool" 2>/dev/null || true)"
    if [ -n "$path" ]; then ln -sfn "$path" "$TOOLS/$tool"; fi
done
# The alias re-execs a script whose shebang is "#!/usr/bin/env bash".
ln -sfn "$BASH" "$TOOLS/bash"

empty_data="$WORK/empty-data"
mkdir -p "$empty_data"

run_setup() { # home [VAR=value...]: a clean session unless the caller sets one
    local h="$1"
    shift
    env -u XDG_CURRENT_DESKTOP -u XDG_SESSION_DESKTOP -u DESKTOP_SESSION \
        -u XDG_DATA_DIRS -u XDG_DATA_HOME HOME="$h" "$@" "$BASH" "$S"
}

run_alias() { # home [VAR=value...]
    local h="$1"
    shift
    env -u XDG_CURRENT_DESKTOP -u XDG_SESSION_DESKTOP -u DESKTOP_SESSION \
        -u XDG_DATA_DIRS -u XDG_DATA_HOME HOME="$h" "$@" "$BASH" "$ALIAS"
}

# --- a: a resolvable KDE daemon gets the user override --------------------
kde_bin="$WORK/kde-bin"
mkdir -p "$kde_bin"
printf '#!/bin/sh\nexit 0\n' > "$kde_bin/kwalletd6"
chmod +x "$kde_bin/kwalletd6"

kde_h="$(home kde)"
h="$kde_h"
out="$(run_setup "$h" PATH="$kde_bin:$TOOLS" XDG_DATA_DIRS="$empty_data" 2>&1)"
rc=$?
check "a: exit 0" test "$rc" -eq 0
check "a: the override is written" test -f "$(frag "$h")"
check "a: it declares org.freedesktop.secrets" grep -qxF 'Name=org.freedesktop.secrets' "$(frag "$h")"
check "a: Exec names the resolved kwalletd6" grep -qxF "Exec=$kde_bin/kwalletd6" "$(frag "$h")"
check "a: the chosen provider is reported" grep -qiF 'kwalletd' <<< "$out"

cp "$(frag "$h")" "$WORK/kde.once"
run_setup "$h" PATH="$kde_bin:$TOOLS" XDG_DATA_DIRS="$empty_data" > /dev/null 2>&1
rc=$?
check "a: a second run exits 0" test "$rc" -eq 0
check "a: a second run is byte-identical" cmp -s "$WORK/kde.once" "$(frag "$h")"

# --- b: no KDE daemon, a system file for gnome-keyring, a stale override --
gk_bin="$WORK/gnome-bin"
mkdir -p "$gk_bin"
printf '#!/bin/sh\nexit 0\n' > "$gk_bin/gnome-keyring-daemon"
chmod +x "$gk_bin/gnome-keyring-daemon"

data="$WORK/data"
mkdir -p "$data/dbus-1/services"
cat > "$data/dbus-1/services/org.freedesktop.secrets.service" <<SVC
[D-BUS Service]
Name=org.freedesktop.secrets
Exec=$gk_bin/gnome-keyring-daemon --start --foreground --components=secrets
SVC

h="$(home gnome)"
stale "$h"
out="$(run_setup "$h" PATH="$gk_bin:$TOOLS" XDG_DATA_DIRS="$data" 2>&1)"
rc=$?
check "b: exit 0" test "$rc" -eq 0
check "b: the stale override is gone" test ! -e "$(frag "$h")"
check "b: the removal is reported" grep -qiF 'removed' <<< "$out"
check "b: gnome-keyring is named as the provider" grep -qF 'provider: gnome-keyring-daemon' <<< "$out"

# --- c: a second run of either branch is a no-op that exits 0 -------------
out="$(run_setup "$h" PATH="$gk_bin:$TOOLS" XDG_DATA_DIRS="$data" 2>&1)"
rc=$?
check "c: a second gnome-keyring run exits 0" test "$rc" -eq 0
check "c: the override stays gone" test ! -e "$(frag "$h")"
check "c: it still reports gnome-keyring" grep -qF 'provider: gnome-keyring-daemon' <<< "$out"
check "c: a second KDE run keeps one Exec line" test "$(grep -c '^Exec=' "$(frag "$kde_h")")" -eq 1
check "c: a second gnome-keyring run writes nothing" test ! -e "$(frag "$h")"

# --- d: the Arch path is never baked into either script -------------------
check "d: the literal /usr/bin/kwalletd5 never appears in bin/setup-secrets-service" \
    lacks '/usr/bin/kwalletd5' "$S"
check "d: the literal /usr/bin/kwalletd5 never appears in bin/setup-kde-secrets-service" \
    lacks '/usr/bin/kwalletd5' "$ALIAS"

# --- e: the fail message names both providers -----------------------------
check "e: the source names gnome-keyring" grep -qF 'gnome-keyring' "$S"
check "e: the source names a KDE daemon" grep -qE 'kwalletd|ksecretd' "$S"

# --- f: the alias is deprecated and delegates ----------------------------
h="$(home alias)"
err="$WORK/alias.err"
out="$(run_alias "$h" PATH="$kde_bin:$TOOLS" XDG_DATA_DIRS="$empty_data" 2> "$err")"
rc=$?
check "f: the alias exits 0" test "$rc" -eq 0
check "f: the alias prints a deprecation line" grep -qiF 'deprecat' "$err"
check "f: the deprecation names setup-secrets-service" grep -qF 'setup-secrets-service' "$err"
check "f: it delegated: the override is written" test -f "$(frag "$h")"

if [ "$failures" -ne 0 ]; then
    printf '\n%d checks failed\n' "$failures" >&2
    exit 1
fi
printf '\nOK: the desktop provider owns org.freedesktop.secrets\n'
