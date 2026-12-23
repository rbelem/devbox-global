#!/usr/bin/env bash
# Unit tests for the nixos-rebuild output parser in bin/system-update.
#
# Every human-readable nixos-rebuild / switch-to-configuration shape the
# pipeline recognizes lives in one marked helper block. These fixtures pin:
#   * the structured result symlink wins over the Done line, with log fallback
#   * the latest switch-to-configuration warning after the run marker
#   * changed system units, user units, and their combined output
#   * all password-required phrases that become the needs-sudo phase
#
# Usage: tests/usage/rebuild-output.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

HELPERS="$WORK/rebuild-helpers.sh"
sed -n '/^# >>> nixos-rebuild output parsing/,/^# <<< nixos-rebuild output parsing/p' \
    "$REPO/bin/system-update" > "$HELPERS"
if [[ ! -s "$HELPERS" ]]; then
    echo "FAIL: could not extract the rebuild output parser from bin/system-update" >&2
    exit 1
fi
# shellcheck source=/dev/null
source "$HELPERS"

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

mkdir -p "$WORK/repo" "$WORK/store/structured" "$WORK/store/from-log"

# -- built system: result symlink preferred, stdout line as fallback ---------
ln -s "$WORK/store/structured" "$WORK/repo/result"
printf 'Done. The new configuration is %s\n' "$WORK/store/from-log" > "$WORK/build.log"
got="$(rebuild_built_system "$WORK/repo" "$WORK/build.log" 1)"
if [[ "$got" == "$WORK/store/structured" ]]; then
    ok "result symlink is the structured built-system source"
else
    bad "result symlink is the structured built-system source"
    printf '  got: %s\n' "$got" >&2
fi

rm "$WORK/repo/result"
got="$(rebuild_built_system "$WORK/repo" "$WORK/build.log" 0)"
if [[ "$got" == "$WORK/store/from-log" ]]; then
    ok "the Done line remains a fallback when result is absent"
else
    bad "the Done line remains a fallback when result is absent"
    printf '  got: %s\n' "$got" >&2
fi

: > "$WORK/empty.log"
got="$(rebuild_built_system "$WORK/repo" "$WORK/empty.log" 0)"
if [[ -z "$got" ]]; then
    ok "no result and no Done line yields no built system"
else
    bad "no result and no Done line yields no built system"
    printf '  got: %s\n' "$got" >&2
fi

# -- switch output: ignored lines before marker, variants after --------------
cat > "$WORK/switch.log" <<'LOG'
warning: the following user units failed: old.service
NOT restarting the following user units: old.service
sudo: a password is required
LOG
marker="$(wc -l < "$WORK/switch.log")"
cat >> "$WORK/switch.log" <<'LOG'
warning: the following user units failed: first.service
warning: the following user units failed: omarchy-hyprland.service, omarchy-session.target
NOT restarting the following changed units: greetd.service
LOG
got="$(rebuild_failed_user_units "$WORK/switch.log" "$marker")"
if [[ "$got" == "omarchy-hyprland.service, omarchy-session.target" ]]; then
    ok "the latest failed user-units line after the marker is returned"
else
    bad "the latest failed user-units line after the marker is returned"
    printf '  got: %s\n' "$got" >&2
fi

if rebuild_left_live_units "$WORK/switch.log" "$marker"; then
    ok "a skipped changed system unit keeps the old generation"
else
    bad "a skipped changed system unit keeps the old generation"
fi

printf 'NOT restarting the following user units: omarchy-hyprland.service\n' > "$WORK/user.log"
if rebuild_left_live_units "$WORK/user.log" 0; then
    ok "a skipped user unit keeps the old generation"
else
    bad "a skipped user unit keeps the old generation"
fi

printf 'error: unrelated failure\n' > "$WORK/none.log"
if rebuild_left_live_units "$WORK/none.log" 0; then
    bad "unrelated output does not retain the old generation"
else
    ok "unrelated output does not retain the old generation"
fi

printf 'NOT restarting the following user units: old.service\n' > "$WORK/prefix.log"
old_lines="$(wc -l < "$WORK/prefix.log")"
if rebuild_left_live_units "$WORK/prefix.log" "$old_lines"; then
    bad "a skipped unit before the marker is ignored"
else
    ok "a skipped unit before the marker is ignored"
fi

# -- password phrases become needs-sudo, old lines stay ignored --------------
for phrase in "password is required" "terminal is required" "no tty present" "askpass"; do
    printf 'sudo: %s\n' "$phrase" > "$WORK/pass.log"
    if rebuild_needs_password "$WORK/pass.log" 0; then
        ok "password phrase detected: $phrase"
    else
        bad "password phrase detected: $phrase"
    fi
done
if rebuild_needs_password "$WORK/switch.log" "$marker"; then
    bad "a password phrase before the marker is ignored"
else
    ok "a password phrase before the marker is ignored"
fi

if (( failures > 0 )); then
    printf '%d rebuild-output test(s) failed\n' "$failures" >&2
    exit 1
fi
printf 'all rebuild-output tests passed\n'
