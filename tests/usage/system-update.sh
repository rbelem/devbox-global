#!/usr/bin/env bash
# Offline tests for bin/system-update.
#
# The pipeline runs against throwaway git repositories with fake devbox, nix,
# sudo and usage-profile binaries on PATH. No network, no sudo, no rebuild.
# The contract under test: the idle gate can stop the run, dirty repos are
# left alone, each repo gets its own atomic commit pushed to its fake
# origin (never forced), the privileged commands are the documented ones,
# and a password-less failure becomes the needs-sudo phase instead of a crash.
#
# Usage: tests/usage/system-update.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
SU="$REPO/bin/system-update"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/system-update.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
# A caller such as a pre-commit hook may point git at an outer repository;
# the throwaway repos below must use their own git environment.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES

make_fakes() {
    mkdir -p "$WORK/fakebin"
    cat > "$WORK/fakebin/devbox" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'devbox %s\n' "$*" >> "$FAKE_LOG"
case "$*" in
    "global path") printf '%s\n' "$FAKE_GLOBAL" ;;
    "global update --no-install")
        if [[ "${FAKE_NO_CHANGES:-}" == "1" ]]; then
            exit 0
        fi
        if [[ "${FAKE_TOUCH_REPO:-}" == "1" ]]; then
            printf 'user edit\n' >> "$DEVBOX_GLOBAL_REPO/AGENTS.md"
        fi
        if [[ "${FAKE_DEVBOX_FAIL:-}" == "update" ]]; then
            echo "fake devbox: update failed" >&2
            exit 1
        fi
        printf '{"packages":{"jq":"latest","newpkg":"latest"}}\n' > "$FAKE_GLOBAL/devbox.json"
        if grep -q '# bumped' "$DEVBOX_GLOBAL_REPO/devbox.d/pkg/flake.nix" 2>/dev/null; then
            printf '{"locked":true,"bumped":true}\n' > "$FAKE_GLOBAL/devbox.lock"
        else
            printf '{"locked":true}\n' > "$FAKE_GLOBAL/devbox.lock"
        fi
        ;;
    "global run update-flake -- -a")
        printf '  hold: pkg — test hold\n'
        [[ "${FAKE_NO_CHANGES:-}" == "1" ]] && exit 0
        printf '# bumped\n' >> "$FAKE_GLOBAL/devbox.d/pkg/flake.nix"
        ;;
    "global install")
        if [[ "${FAKE_DEVBOX_FAIL:-}" == "install" ]]; then
            echo "fake devbox: install failed (token gho_abcdefghijklmnopqrstuvwxyz0123456789)" >&2
            exit 1
        fi
        if [[ "${FAKE_DEVBOX_FAIL:-}" == "install-once" && ! -f "$FAKE_LOG.install-failed" ]]; then
            touch "$FAKE_LOG.install-failed"
            echo "error: unrecoverable HTTP protocol violation" >&2
            exit 1
        fi
        ;;
    "global run setup-desktop-entries") ;;
    "global run config-sync -- --sync --delete")
        cp "$DEVBOX_GLOBAL_REPO/devbox.json" "$FAKE_GLOBAL/devbox.json"
        cp "$DEVBOX_GLOBAL_REPO/devbox.lock" "$FAKE_GLOBAL/devbox.lock"
        cp -a "$DEVBOX_GLOBAL_REPO/devbox.d/." "$FAKE_GLOBAL/devbox.d/"
        ;;
    "global run config-sync -- --reverse --sync")
        cp "$FAKE_GLOBAL/devbox.json" "$DEVBOX_GLOBAL_REPO/devbox.json"
        cp "$FAKE_GLOBAL/devbox.lock" "$DEVBOX_GLOBAL_REPO/devbox.lock"
        cp -a "$FAKE_GLOBAL/devbox.d/." "$DEVBOX_GLOBAL_REPO/devbox.d/"
        [[ "${FAKE_NO_CHANGES:-}" == "1" ]] || printf '#!/bin/sh\n' > "$DEVBOX_GLOBAL_REPO/bin/new-tool"
        ;;
    *) printf 'fake devbox: unexpected args: %s\n' "$*" >&2; exit 2 ;;
esac
SH
    cat > "$WORK/fakebin/nix" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'nix %s\n' "$*" >> "$FAKE_LOG"
if [[ "$*" == "store gc" ]]; then
    exit 0
fi
[[ "$*" == "flake update" ]] || { echo "fake nix: $*" >&2; exit 2; }
[[ "${FAKE_NIX_NO_CHANGE:-}" == "1" ]] && exit 0
printf '# refreshed\n' >> flake.lock
SH
    cat > "$WORK/fakebin/gh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'gh %s\n' "$*" >> "$FAKE_LOG"
if [[ "$*" == "auth token" && -n "${FAKE_GH_KEYRING_TOKEN:-}" ]]; then
    printf 'gh-keyring-token-used\n' >> "$FAKE_LOG"
    printf '%s\n' "$FAKE_GH_KEYRING_TOKEN"
    exit 0
fi
if [[ "${FAKE_GH_FAIL:-}" == "1" ]]; then
    echo "gh: not authenticated" >&2
    exit 1
fi
if [[ "${FAKE_GH_FAIL_ONCE:-}" == "1" && ! -f "$FAKE_LOG.gh-failed-once" ]]; then
    touch "$FAKE_LOG.gh-failed-once"
    echo "gh: temporary API failure" >&2
    exit 1
fi
if [[ -z "${GH_TOKEN:-}" ]]; then
    echo "gh: no secrets cache" >&2
    exit 1
fi
printf 'gh-api-ok\n' >> "$FAKE_LOG"
exit 0
SH
    cat > "$WORK/fakebin/nixos-rebuild" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'nixos-rebuild %s\n' "$*" >> "$FAKE_LOG"
printf 'nix-config %s\n' "${NIX_CONFIG//$'\n'/;}" >> "$FAKE_LOG"
if [[ "${NIX_CONFIG:-}" != *"sandbox = true"* ]]; then
    echo "fake nixos-rebuild: system build requires sandbox = true (got: ${NIX_CONFIG:-})" >&2
    exit 1
fi
if [[ "$1" == "build" && "${FAKE_BUILD_FAIL:-}" == "1" ]]; then
    echo "error: build failed" >&2
    exit 1
fi
if [[ "$1" == "build" ]]; then
    if [[ -n "${FAKE_BUILT_SYSTEM:-}" ]]; then
        echo "Done. The new configuration is $FAKE_BUILT_SYSTEM"
    fi
    touch "$FAKE_LOG.build-done"
fi
exit 0
SH
    cat > "$WORK/fakebin/sudo" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'sudo %s\n' "$*" >> "$FAKE_LOG"
if [[ "$*" == *nixos-rebuild* && "${NIX_CONFIG:-}" != *"sandbox = true"* ]]; then
    echo "fake sudo: system switch requires sandbox = true (got: ${NIX_CONFIG:-})" >&2
    exit 1
fi
if [[ "${FAKE_SUDO_FAIL:-}" == "rebuild" && "$*" == *nixos-rebuild* ]]; then
    echo "sudo: a password is required" >&2
    exit 1
fi
if [[ "${FAKE_SWITCH_UNITS_FAIL:-}" == "1" && "$*" == *nixos-rebuild* ]]; then
    echo "warning: the following user units failed: omarchy-hyprland.service, omarchy-session.target" >&2
    echo "warning: user activation for rodrigo failed" >&2
    exit 4
fi
if [[ "${FAKE_SWITCH_SKIP_UNITS:-}" == "1" && "$*" == *nixos-rebuild* ]]; then
    echo "NOT restarting the following user units: omarchy-hyprland.service" >&2
    exit 0
fi
if [[ "${FAKE_SWITCH_SKIP_CHANGED_UNITS:-}" == "1" && "$*" == *nixos-rebuild* ]]; then
    echo "NOT restarting the following changed units: greetd.service" >&2
    exit 0
fi
exit 0
SH
    cat > "$WORK/fakebin/usage-profile" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'usage-profile %s\n' "$*" >> "$FAKE_LOG"
case "$1" in
    safe)
        if [[ "${FAKE_UNSAFE:-}" == "1" ]] ||
           { [[ "${FAKE_UNSAFE:-}" == "after-build" ]] && [[ -f "$FAKE_LOG.build-done" ]]; }; then
            printf '{"safe": false, "reasons": ["input-now"]}\n'
            exit 2
        fi
        printf '{"safe": true, "reasons": []}\n'
        ;;
    status) printf '{"idle_seconds": 3600, "fresh": true}\n' ;;
    *) exit 0 ;;
esac
SH
    chmod +x "$WORK/fakebin/"*
}

make_repos() {
    rm -rf "$WORK/devbox-global" "$WORK/nix-config" "$WORK/global" "$WORK/devbox-global-origin.git" "$WORK/nix-config-origin.git" "$WORK/diverged-clone"
    mkdir -p "$WORK/devbox-global/devbox.d/pkg" "$WORK/devbox-global/tests/detection" "$WORK/devbox-global/bin"
    printf 'agents\n' > "$WORK/devbox-global/AGENTS.md"
    printf 'old contract\n' > "$WORK/devbox-global/tests/detection/expected.tsv"
    cat > "$WORK/devbox-global/bin/refresh-detection" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf 'refresh-detection %s\n' "$*" >> "$FAKE_LOG"
if [[ " $* " != *" --changed "* ]]; then
    rm -f "$FAKE_LOG.repair-needed"
fi
printf 'fresh contract\n' > "$DEVBOX_GLOBAL_REPO/tests/detection/expected.tsv"
SH
    chmod +x "$WORK/devbox-global/bin/refresh-detection"
    cat > "$WORK/devbox-global/devbox.json" <<'JSON'
{"packages":{"jq":"latest"}}
JSON
    printf '{"locked":false}\n' > "$WORK/devbox-global/devbox.lock"
    printf '{ }\n' > "$WORK/devbox-global/devbox.d/pkg/flake.nix"
    printf 'Hold: test\n' > "$WORK/devbox-global/devbox.d/pkg/HOLD"
    cat > "$WORK/devbox-global/tests/run-checks.sh" <<SH
#!/usr/bin/env bash
if [[ -f "$WORK/fake.log.repair-needed" ]]; then
    echo "MISMATCH pkg installed: expected '1', got '2'"
    exit 1
fi
touch "$WORK/checks-ran"
SH
    chmod +x "$WORK/devbox-global/tests/run-checks.sh"
    git -C "$WORK/devbox-global" init -q -b main
    git -C "$WORK/devbox-global" config user.name test
    git -C "$WORK/devbox-global" config user.email test@example.invalid
    git -C "$WORK/devbox-global" add .
    git -C "$WORK/devbox-global" commit -q -m initial
    git init -q --bare -b main "$WORK/devbox-global-origin.git"
    git -C "$WORK/devbox-global" remote add origin "$WORK/devbox-global-origin.git"
    git -C "$WORK/devbox-global" push -q origin main
    # The pipeline already ran the suite; its own commit must not run it again.
    printf '#!/bin/sh\nexit 1\n' > "$WORK/devbox-global/.git/hooks/pre-commit"
    chmod +x "$WORK/devbox-global/.git/hooks/pre-commit"

    mkdir -p "$WORK/nix-config"
    printf '{ outputs = { }; }\n' > "$WORK/nix-config/flake.nix"
    printf '{"nodes":{}}\n' > "$WORK/nix-config/flake.lock"
    git -C "$WORK/nix-config" init -q -b main
    git -C "$WORK/nix-config" config user.name test
    git -C "$WORK/nix-config" config user.email test@example.invalid
    git -C "$WORK/nix-config" add .
    git -C "$WORK/nix-config" commit -q -m initial
    git init -q --bare -b main "$WORK/nix-config-origin.git"
    git -C "$WORK/nix-config" remote add origin "$WORK/nix-config-origin.git"
    git -C "$WORK/nix-config" push -q origin main

    mkdir -p "$WORK/runtime"
    printf 'export GITHUB_TOKEN=from-cache\n' > "$WORK/runtime/devbox-secrets.sh"

    mkdir -p "$WORK/global/devbox.d/pkg"
    cp "$WORK/devbox-global/devbox.json" "$WORK/global/devbox.json"
    cp "$WORK/devbox-global/devbox.lock" "$WORK/global/devbox.lock"
    cp "$WORK/devbox-global/devbox.d/pkg/flake.nix" "$WORK/global/devbox.d/pkg/flake.nix"
    : > "$WORK/fake.log"
    rm -f "$WORK/fake.log.build-done" "$WORK/fake.log.install-failed" "$WORK/fake.log.repair-needed" "$WORK/fake.log.gh-failed-once" "$WORK/checks-ran" "$WORK/state/updates.jsonl" "$WORK/state/update-state.json"
}

run_update() {
    env -u GH_TOKEN -u GITHUB_TOKEN \
    DEVBOX_USAGE_STATE="$WORK/state" \
    XDG_RUNTIME_DIR="$WORK/runtime" \
    USAGE_PROFILE_BIN="$WORK/fakebin/usage-profile" \
    DEVBOX_GLOBAL_REPO="$WORK/devbox-global" \
    NIX_CONFIG_REPO="$WORK/nix-config" \
    NIX_HOST=testhost \
    SYSTEM_UPDATE_COOLDOWN="${SYSTEM_UPDATE_COOLDOWN_OVERRIDE:-0}" \
    SYSTEM_UPDATE_RETRY_DELAY="${SYSTEM_UPDATE_RETRY_DELAY_OVERRIDE:-0}" \
    SYSTEM_BUILD_MIN_FREE="${SYSTEM_BUILD_MIN_FREE_OVERRIDE:-0}" \
    NIX_CONFIG=$'experimental-features = nix-command flakes\nsandbox = false' \
    FAKE_GLOBAL="$WORK/global" \
    DEVBOX_GLOBAL_REPO="$WORK/devbox-global" \
    FAKE_LOG="$WORK/fake.log" \
    PATH="$WORK/fakebin:$PATH" \
    "$SU" "$@"
}

commit_count() { git -C "$1" rev-list --count HEAD; }

make_fakes

# -- a clean run updates, checks, commits each repo, then rebuilds ---------
make_repos
if run_update --force --json >"$WORK/out.json" 2>"$WORK/err.txt"; then
    ok "clean run exits 0"
else
    bad "clean run exits 0"
    cat "$WORK/err.txt" >&2
fi
python3 - "$WORK/out.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["phase"] == "updated", d
assert d["changed"] is True, d
assert len(d["commits"]) == 2, d
assert "held: pkg" in d["detail"], d
assert "nix-config:" in d["detail"] and "rebuild complete" in d["detail"], d
assert d["detail"].count("devbox-global:") == 1, d
assert d["detail"].count("nix-config:") == 1, d
PY
if (( $? == 0 )); then ok "result says updated with two commits"; else bad "result says updated with two commits"; fi
log="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["log"])' "$WORK/out.json")"
if python3 - "$log" <<'PY'
import sys
lines = open(sys.argv[1]).read().splitlines()
assert not any(line.startswith("sandbox = true") for line in lines)
assert any(line.startswith("+ (cd ") and "NIX_CONFIG=" in line and "sandbox = true" in line for line in lines)
PY
then ok "a command with a multi-line env value stays on one log line"
else bad "a command with a multi-line env value stays on one log line"
fi
[[ -f "$WORK/checks-ran" ]] && ok "the repo checks ran" || bad "the repo checks ran"
[[ "$(commit_count "$WORK/devbox-global")" == 2 ]] && ok "devbox-global has one update commit" || bad "devbox-global has one update commit"
[[ "$(git -C "$WORK/devbox-global" log -1 --format=%s)" == "chore(update): bump pkg" ]] && ok "the commit names the bumped flake" || bad "the commit names the bumped flake"
grep -q "global run config-sync -- --sync --delete" "$WORK/fake.log" && ok "the committed repo is forward-synced first" || bad "the committed repo is forward-synced first"
forward_line="$(grep -n 'config-sync -- --sync' "$WORK/fake.log" | head -1 | cut -d: -f1)"
update_line="$(grep -n 'global update --no-install' "$WORK/fake.log" | head -1 | cut -d: -f1)"
if [[ -n "$forward_line" && -n "$update_line" && "$forward_line" -lt "$update_line" ]]; then
    ok "the forward sync runs before the update"
else
    bad "the forward sync runs before the update"
fi
grep -q "global update --no-install" "$WORK/fake.log" && ok "the lockfile is updated without installing" || bad "the lockfile is updated without installing"
grep -q "refresh-detection --changed" "$WORK/fake.log" && ok "the contract refresh ran" || bad "the contract refresh ran"
grep -q "^devbox global install$" "$WORK/fake.log" && ok "the updated pins are built and installed" || bad "the updated pins are built and installed"
flake_line="$(grep -n 'devbox global run update-flake' "$WORK/fake.log" | head -1 | cut -d: -f1)"
install_line="$(grep -n 'devbox global install' "$WORK/fake.log" | head -1 | cut -d: -f1)"
if [[ -n "$flake_line" && -n "$install_line" && "$flake_line" -lt "$install_line" ]]; then
    ok "the install runs after the flake bump"
else
    bad "the install runs after the flake bump"
fi
desktop_line="$(grep -n 'devbox global run setup-desktop-entries' "$WORK/fake.log" | head -1 | cut -d: -f1)"
first_reverse_line="$(grep -n 'config-sync -- --reverse --sync' "$WORK/fake.log" | head -1 | cut -d: -f1)"
if [[ -n "$install_line" && -n "$desktop_line" && -n "$first_reverse_line" && "$install_line" -lt "$desktop_line" && "$desktop_line" -lt "$first_reverse_line" ]]; then
    ok "desktop entries are relinked after install and before the reverse sync"
else
    bad "desktop entries are relinked after install and before the reverse sync"
fi
update_count="$(grep -c '^devbox global update --no-install$' "$WORK/fake.log")"
refresh_line="$(grep -n '^devbox global update --no-install$' "$WORK/fake.log" | tail -1 | cut -d: -f1)"
first_reverse_line="$(grep -n 'config-sync -- --reverse --sync' "$WORK/fake.log" | head -1 | cut -d: -f1)"
last_reverse_line="$(grep -n 'config-sync -- --reverse --sync' "$WORK/fake.log" | tail -1 | cut -d: -f1)"
if [[ "$update_count" == 2 && -n "$refresh_line" && -n "$first_reverse_line" && -n "$last_reverse_line" && "$first_reverse_line" -lt "$refresh_line" && "$refresh_line" -lt "$last_reverse_line" ]]; then
    ok "the lockfile is refreshed after the reverse sync and reversed to the repo"
else
    bad "the lockfile is refreshed after the reverse sync and reversed to the repo"
    cat "$WORK/fake.log" >&2
fi
grep -q "gh-api-ok" "$WORK/fake.log" && ok "the gh preflight used the cached token" || bad "the gh preflight used the cached token"
[[ "$(commit_count "$WORK/nix-config")" == 2 ]] && ok "nix-config has one flake commit" || bad "nix-config has one flake commit"
[[ "$(git -C "$WORK/devbox-global-origin.git" rev-parse refs/heads/main)" == "$(git -C "$WORK/devbox-global" rev-parse HEAD)" ]] && ok "the devbox-global push advanced its remote to the new commit" || bad "the devbox-global push advanced its remote to the new commit"
[[ "$(git -C "$WORK/nix-config-origin.git" rev-parse refs/heads/main)" == "$(git -C "$WORK/nix-config" rev-parse HEAD)" ]] && ok "the nix-config push advanced its remote to the new commit" || bad "the nix-config push advanced its remote to the new commit"
python3 -c 'import json,re,sys; d=json.load(open(sys.argv[1])); assert re.search(r"devbox-global:[0-9a-f]+ pushed", d["detail"]), d; assert re.search(r"nix-config:[0-9a-f]+ pushed", d["detail"]), d' "$WORK/out.json" && ok "the detail records both pushes" || bad "the detail records both pushes"
git -C "$WORK/devbox-global" show --format= --name-only HEAD >"$WORK/db-files"
if grep -qx "devbox.json" "$WORK/db-files" && grep -qx "devbox.d/pkg/flake.nix" "$WORK/db-files" && grep -qx "tests/detection/expected.tsv" "$WORK/db-files" && grep -qx "bin/new-tool" "$WORK/db-files"; then
    ok "the devbox commit holds the updated files, the contract and a new synced file"
else
    bad "the devbox commit holds only the updated files"
    cat "$WORK/db-files" >&2
fi
if grep -qx "devbox.lock" "$WORK/db-files" && grep -q '"bumped":true' "$WORK/devbox-global/devbox.lock"; then
    ok "the bump commit carries the refreshed lockfile"
else
    bad "the bump commit carries the refreshed lockfile"
    cat "$WORK/devbox-global/devbox.lock" >&2
fi
if grep -q "nix-env -p /nix/var/nix/profiles/system --delete-generations +1" "$WORK/fake.log" &&
   grep -q "nixos-rebuild switch --flake .#testhost" "$WORK/fake.log"; then
    ok "the documented privileged commands ran"
else
    bad "the documented privileged commands ran"
    cat "$WORK/fake.log" >&2
fi
rebuild_line="$(grep -n 'nixos-rebuild switch' "$WORK/fake.log" | head -1 | cut -d: -f1)"
cleanup_line="$(grep -n 'nix-env -p' "$WORK/fake.log" | head -1 | cut -d: -f1)"
if [[ -n "$rebuild_line" && -n "$cleanup_line" && "$rebuild_line" -lt "$cleanup_line" ]]; then
    ok "the rebuild runs before the generation prune"
else
    bad "the rebuild runs before the generation prune"
fi
build_line="$(grep -n 'nixos-rebuild build' "$WORK/fake.log" | head -1 | cut -d: -f1)"
if [[ -n "$build_line" && -n "$rebuild_line" && "$build_line" -lt "$rebuild_line" ]]; then
    ok "the system is pre-built before the switch"
else
    bad "the system is pre-built before the switch"
fi

# -- a second run inside the cooldown does nothing ------------------------
if SYSTEM_UPDATE_COOLDOWN_OVERRIDE=3600 run_update --json >"$WORK/out2.json" 2>/dev/null; then
    ok "cooldown run exits 0"
else
    bad "cooldown run exits 0"
fi
if python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="deferred" and "cooldown" in d["detail"], d' "$WORK/out2.json"; then
    ok "cooldown defers the next run"
else
    bad "cooldown defers the next run"
fi

# -- an unchanged system is not switched again ---------------------------
make_repos
current_system="$(readlink -f /run/current-system)"
FAKE_BUILT_SYSTEM="$current_system" run_update --force --json >"$WORK/out-active.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated" and "system already active" in d["detail"], d' "$WORK/out-active.json" && ok "an unchanged build reports the system already active" || bad "an unchanged build reports the system already active"
grep -q "nixos-rebuild switch" "$WORK/fake.log" && bad "an already active system is not switched again" || ok "an already active system is not switched again"
grep -q "nix-env -p /nix/var/nix/profiles/system" "$WORK/fake.log" && bad "an already active system skips generation pruning" || ok "an already active system skips generation pruning"

# -- a live unit left on its old definition keeps the old generation ------
make_repos
FAKE_SWITCH_SKIP_UNITS=1 run_update --force --json >"$WORK/out-kept.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated" and "previous generation kept" in d["detail"] and "rebuild complete" in d["detail"], d' "$WORK/out-kept.json" && ok "a skipped live unit keeps the previous generation" || bad "a skipped live unit keeps the previous generation"
grep -q "nix-env -p /nix/var/nix/profiles/system" "$WORK/fake.log" && bad "old generation is not pruned while live units run from it" || ok "old generation is not pruned while live units run from it"

# -- a skipped system unit also keeps the previous generation --------------
make_repos
FAKE_SWITCH_SKIP_CHANGED_UNITS=1 run_update --force --json >"$WORK/out-kept-changed.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated" and "previous generation kept" in d["detail"] and "rebuild complete" in d["detail"], d' "$WORK/out-kept-changed.json" && ok "a skipped changed system unit keeps the previous generation" || bad "a skipped changed system unit keeps the previous generation"
grep -q "nix-env -p /nix/var/nix/profiles/system" "$WORK/fake.log" && bad "old generation is not pruned while a skipped system unit runs" || ok "old generation is not pruned while a skipped system unit runs"

# -- a dirty nix-config tree is never evaluated or activated ----------------
make_repos
printf '{ outputs = { }; } # local edit\n' > "$WORK/nix-config/flake.nix"
run_update --force --json >"$WORK/out-nixdirty.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated" and "nix-config dirty" in d["detail"], d' "$WORK/out-nixdirty.json" && ok "a dirty nix-config tree is reported and skipped" || bad "a dirty nix-config tree is reported and skipped"
grep -q "nix flake update" "$WORK/fake.log" && bad "a dirty nix-config tree is not evaluated" || ok "a dirty nix-config tree is not evaluated"
grep -q "nixos-rebuild" "$WORK/fake.log" && bad "a dirty nix-config tree is not rebuilt" || ok "a dirty nix-config tree is not rebuilt"
[[ "$(commit_count "$WORK/nix-config")" == 1 ]] && ok "a dirty nix-config tree gets no commit" || bad "a dirty nix-config tree gets no commit"

# -- a pending flake.lock is saved instead of blocking the nix update ------
make_repos
printf '# pending flake input\n' >> "$WORK/nix-config/flake.lock"
run_update --force --json >"$WORK/out-pending.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated" and any(c.startswith("nix-config:") for c in d["commits"]), d' "$WORK/out-pending.json" && ok "a pending flake.lock is saved and the update runs" || bad "a pending flake.lock is saved and the update runs"
grep -q "nix flake update" "$WORK/fake.log" && ok "the nix half ran after saving the pending lock" || bad "the nix half ran after saving the pending lock"
grep -q '# pending flake input' "$WORK/nix-config/flake.lock" && ok "the pending flake.lock change is committed" || bad "the pending flake.lock change is committed"
[[ "$(commit_count "$WORK/nix-config")" == 3 ]] && ok "the pending and refreshed flake.lock are both committed" || bad "the pending and refreshed flake.lock are both committed"

# -- a pre-existing contract drift is repaired and the checks retried ------
make_repos
touch "$WORK/fake.log.repair-needed"
run_update --force --json >"$WORK/out-repair.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated" and "contract repaired: pkg" in d["detail"], d' "$WORK/out-repair.json" && ok "a drifted contract is repaired before the commit" || bad "a drifted contract is repaired before the commit"
grep -q "refresh-detection pkg" "$WORK/fake.log" && ok "the drifted row was refreshed" || bad "the drifted row was refreshed"
git -C "$WORK/devbox-global" show --format= --name-only HEAD | grep -qx "tests/detection/expected.tsv" && ok "the repaired contract is committed" || bad "the repaired contract is committed"

# -- an unauthenticated gh stops before the global copy is touched --------
make_repos
FAKE_GH_FAIL=1 run_update --force --json >"$WORK/out-gh.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="failed" and "gh is not authenticated" in d["detail"], d' "$WORK/out-gh.json" && ok "an unauthenticated gh fails with a clear detail" || bad "an unauthenticated gh fails with a clear detail"
grep -q "devbox global update" "$WORK/fake.log" && bad "the global copy is not touched before the gh preflight" || ok "the global copy is not touched before the gh preflight"

# -- a transient gh API failure is retried before giving up --------------
make_repos
FAKE_GH_FAIL_ONCE=1 run_update --force --json >"$WORK/out-ghretry.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated", d' "$WORK/out-ghretry.json" && ok "a transient gh API failure is retried" || bad "a transient gh API failure is retried"
grep -q "gh-api-ok" "$WORK/fake.log" && ok "the gh preflight succeeded after the retry" || bad "the gh preflight succeeded after the retry"

# -- a missing cached token fails fast naming the missing secret ----------
make_repos
: > "$WORK/runtime/devbox-secrets.sh"
run_update --force --json >"$WORK/out-notoken.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="failed" and "no GitHub token in the secrets cache, gh keyring, or git credential helper" in d["detail"], d' "$WORK/out-notoken.json" && ok "a missing cached token names the missing secret" || bad "a missing cached token names the missing secret"
grep -q "devbox global update" "$WORK/fake.log" && bad "a missing token stops before touching the global copy" || ok "a missing token stops before touching the global copy"

# -- a missing cache token falls back to gh's keyring token ----------------
make_repos
: > "$WORK/runtime/devbox-secrets.sh"
FAKE_GH_KEYRING_TOKEN=from-gh-keyring run_update --force --json >"$WORK/out-keyring.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated" and "rebuild complete" in d["detail"], d' "$WORK/out-keyring.json" && ok "a missing cache token falls back to gh auth token" || bad "a missing cache token falls back to gh auth token"
grep -q 'gh-keyring-token-used' "$WORK/fake.log" && ok "the gh keyring token is used" || bad "the gh keyring token is used"

# -- a missing cache token falls back to the git credential helper --------
make_repos
: > "$WORK/runtime/devbox-secrets.sh"
profile_bin="$WORK/global/.devbox/nix/profile/default/bin"
mkdir -p "$profile_bin"
cat > "$profile_bin/git-credential-oauth" <<'SH'
#!/usr/bin/env bash
cat >/dev/null
printf 'username=oauth2\npassword=from-git-oauth\n'
SH
chmod +x "$profile_bin/git-credential-oauth"
cat > "$WORK/gitconfig" <<'EOF'
[credential]
    helper = oauth
EOF
GIT_CONFIG_GLOBAL="$WORK/gitconfig" GIT_CONFIG_NOSYSTEM=1 run_update --force --json >"$WORK/out-gittoken.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated" and "rebuild complete" in d["detail"], d' "$WORK/out-gittoken.json" && ok "a missing cache token falls back to git credential fill" || bad "a missing cache token falls back to git credential fill"

# -- a failed stage names itself in the phase detail ----------------------
make_repos
FAKE_DEVBOX_FAIL=update run_update --force --json >"$WORK/out-stage.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="failed" and "devbox global update failed" in d["detail"], d' "$WORK/out-stage.json" && ok "a failed stage is named in the detail" || bad "a failed stage is named in the detail"

# -- a failed install is named and commits nothing -----------------------
make_repos
FAKE_DEVBOX_FAIL=install run_update --force --json >"$WORK/out-install.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="failed" and "devbox global install failed" in d["detail"], d' "$WORK/out-install.json" && ok "a failed install is named in the detail" || bad "a failed install is named in the detail"
[[ "$(commit_count "$WORK/devbox-global")" == 1 ]] && ok "a failed install commits nothing" || bad "a failed install commits nothing"
grep -q '# bumped' "$WORK/global/devbox.d/pkg/flake.nix" && bad "a failed install restores the live copy" || ok "a failed install restores the live copy"
log="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["log"])' "$WORK/out-install.json")"
grep -qE 'gh[opsu]_[A-Za-z0-9]{20,}' "$log" && bad "the run log redacts the token" || ok "the run log redacts the token"
grep -q '<redacted>' "$log" && ok "the redaction is recorded" || bad "the redaction is recorded"

# -- a transient install failure is retried -------------------------------
make_repos
FAKE_DEVBOX_FAIL=install-once run_update --force --json >"$WORK/out-retry.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated", d' "$WORK/out-retry.json" && ok "a transient install failure is retried" || bad "a transient install failure is retried"
[[ "$(grep -c '^devbox global install$' "$WORK/fake.log")" == 2 ]] && ok "the install ran twice" || bad "the install ran twice"

# -- a repo edited during the run is not synced over ----------------------
make_repos
FAKE_TOUCH_REPO=1 run_update --force --json >"$WORK/out-race.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="failed" and "changed during" in d["detail"], d' "$WORK/out-race.json" && ok "a repo changed mid-run is reported" || bad "a repo changed mid-run is reported"
grep -q 'user edit' "$WORK/devbox-global/AGENTS.md" && ok "the mid-run edit survives" || bad "the mid-run edit survives"
[[ "$(commit_count "$WORK/devbox-global")" == 1 ]] && ok "a mid-run edit is not committed" || bad "a mid-run edit is not committed"

# -- a dirty repo is never overwritten ------------------------------------
make_repos
printf '{"packages":{"jq":"latest","local":"edit"}}\n' > "$WORK/devbox-global/devbox.json"
before="$(commit_count "$WORK/devbox-global")"
run_update --force --json >"$WORK/out-dirty.json" 2>/dev/null || true
after="$(commit_count "$WORK/devbox-global")"
[[ "$before" == "$after" ]] && ok "dirty devbox-global is left alone" || bad "dirty devbox-global is left alone"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert "devbox-global dirty" in d["detail"] and not d["detail"].startswith(";"), d' "$WORK/out-dirty.json" && ok "dirty repo is reported without a leading separator" || bad "dirty repo is reported without a leading separator"

# -- the idle gate stops an unsafe run ------------------------------------
make_repos
FAKE_UNSAFE=1
if FAKE_UNSAFE=1 run_update --json >"$WORK/out-unsafe.json" 2>/dev/null; then
    ok "unsafe gate exits 0 (deferred, not failed)"
else
    bad "unsafe gate exits 0 (deferred, not failed)"
fi
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="deferred" and "input-now" in d["detail"], d' "$WORK/out-unsafe.json" && ok "unsafe gate reports deferred with its reason" || bad "unsafe gate reports deferred with its reason"
[[ "$(commit_count "$WORK/devbox-global")" == 1 ]] && ok "unsafe gate changed nothing" || bad "unsafe gate changed nothing"

# -- dry run changes nothing ----------------------------------------------
make_repos
run_update --force --dry-run --json >"$WORK/out-dry.json" 2>/dev/null || true
[[ "$(commit_count "$WORK/devbox-global")" == 1 && "$(commit_count "$WORK/nix-config")" == 1 ]] && ok "dry run leaves both repos alone" || bad "dry run leaves both repos alone"
grep -q "sudo nixos-rebuild" "$WORK/fake.log" && bad "dry run does not run sudo" || ok "dry run does not run sudo"

# -- a dirty noop waits for the success window, not an hour ----------------
make_repos
printf '# local\n' >> "$WORK/nix-config/flake.nix"
FAKE_NO_CHANGES=1 run_update --json >"$WORK/out-noop.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="noop" and "nix-config dirty" in d["detail"], d' "$WORK/out-noop.json" && ok "a dirty nix-config noops" || { cat "$WORK/out-noop.json" >&2; git -C "$WORK/devbox-global" show --stat --oneline HEAD >&2; bad "a dirty nix-config noops"; }
SYSTEM_UPDATE_COOLDOWN_OVERRIDE=3600 FAKE_NO_CHANGES=1 run_update --json >"$WORK/out-noop2.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="deferred" and "cooldown" in d["detail"], d' "$WORK/out-noop2.json" && ok "a noop waits for the success window" || bad "a noop waits for the success window"

# -- low free space triggers a full store GC before the pre-build --------
make_repos
SYSTEM_BUILD_MIN_FREE_OVERRIDE=999999999999999 run_update --force --json >"$WORK/out-gc.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated", d' "$WORK/out-gc.json" && ok "a low-disk run still updates after store GC" || bad "a low-disk run still updates after store GC"
gc_line="$(grep -n '^nix store gc$' "$WORK/fake.log" | head -1 | cut -d: -f1)"
gc_build_line="$(grep -n '^nixos-rebuild build' "$WORK/fake.log" | head -1 | cut -d: -f1)"
if [[ -n "$gc_line" && -n "$gc_build_line" && "$gc_line" -lt "$gc_build_line" ]]; then
    ok "store GC runs before the pre-build"
else
    bad "store GC runs before the pre-build"
fi
grep -q 'nix-config .*max-jobs = 1' "$WORK/fake.log" && ok "a low-disk pre-build is limited to one job" || bad "a low-disk pre-build is limited to one job"
grep -q 'nix-config .*build-dir = /home/nix-build' "$WORK/fake.log" && ok "the pre-build keeps temporary files off the root filesystem" || bad "the pre-build keeps temporary files off the root filesystem"

# -- a failed pre-build keeps flake.lock saved ----------------------------
make_repos
before_lock="$(cat "$WORK/nix-config/flake.lock")"
FAKE_BUILD_FAIL=1 run_update --force --json >"$WORK/out-buildfail.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="failed" and "pre-build failed" in d["detail"] and "flake.lock saved" in d["detail"] and any(c.startswith("nix-config:") for c in d["commits"]), d' "$WORK/out-buildfail.json" && ok "a failed pre-build is named and its flake commit kept" || bad "a failed pre-build is named and its flake commit kept"
grep -q '# refreshed' "$WORK/nix-config/flake.lock" && [[ "$(cat "$WORK/nix-config/flake.lock")" != "$before_lock" ]] && ok "a failed pre-build keeps flake.lock saved" || bad "a failed pre-build keeps flake.lock saved"
[[ "$(commit_count "$WORK/nix-config")" == 2 ]] && ok "the flake commit is saved and not reverted" || bad "the flake commit is saved and not reverted"
grep -q "nixos-rebuild switch" "$WORK/fake.log" && bad "a failed pre-build never switches" || ok "a failed pre-build never switches"

# -- a failed pre-build with an already current lock claims no lock save ---
make_repos
before_nolock="$(cat "$WORK/nix-config/flake.lock")"
FAKE_NIX_NO_CHANGE=1 FAKE_BUILD_FAIL=1 run_update --force --json >"$WORK/out-buildfail-nolock.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="failed" and "pre-build failed" in d["detail"] and "flake.lock saved" not in d["detail"], d' "$WORK/out-buildfail-nolock.json" && ok "a failed pre-build with an unchanged lock omits flake.lock saved" || bad "a failed pre-build with an unchanged lock omits flake.lock saved"
[[ "$(commit_count "$WORK/nix-config")" == 1 && "$(cat "$WORK/nix-config/flake.lock")" == "$before_nolock" ]] && ok "an unchanged lock gets no commit" || bad "an unchanged lock gets no commit"

# -- a user back during the build stops the activation ---------------------
make_repos
FAKE_UNSAFE=after-build run_update --force --json >"$WORK/out-after-build.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="rebuild-deferred" and "input-now" in d["detail"], d' "$WORK/out-after-build.json" && ok "a return during the build defers the activation with its reason" || bad "a return during the build defers the activation with its reason"
grep -q "nixos-rebuild build" "$WORK/fake.log" && ok "the pre-build still ran" || bad "the pre-build still ran"
grep -q "nixos-rebuild switch" "$WORK/fake.log" && bad "no switch after the user returned" || ok "no switch after the user returned"

# -- missing NOPASSWD rule becomes needs-sudo, not a failure --------------
make_repos
FAKE_SUDO_FAIL=rebuild run_update --force --json >"$WORK/out-sudo.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="needs-sudo", d' "$WORK/out-sudo.json" && ok "rebuild needing a password reports needs-sudo" || bad "rebuild needing a password reports needs-sudo"
[[ "$(commit_count "$WORK/nix-config")" == 2 ]] && ok "the flake commit survives a rebuild that needs sudo" || bad "the flake commit survives a rebuild that needs sudo"
grep -q "nix-env -p /nix/var/nix/profiles/system" "$WORK/fake.log" && bad "generations are not pruned when the rebuild fails" || ok "generations are not pruned when the rebuild fails"

# -- failed user units are named when a switch fails ---------------------
make_repos
FAKE_SWITCH_UNITS_FAIL=1 run_update --force --json >"$WORK/out-units.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="failed" and "rebuild failed: user units failed: omarchy-hyprland.service, omarchy-session.target" in d["detail"], d' "$WORK/out-units.json" && ok "failed user units are named in a failed rebuild" || bad "failed user units are named in a failed rebuild"
grep -q "nix-env -p /nix/var/nix/profiles/system" "$WORK/fake.log" && bad "generations are not pruned when user units fail" || ok "generations are not pruned when user units fail"

# -- a diverged remote refuses the push and keeps the local commit --------
make_repos
git clone -q "$WORK/devbox-global-origin.git" "$WORK/diverged-clone"
git -C "$WORK/diverged-clone" config user.name test
git -C "$WORK/diverged-clone" config user.email test@example.invalid
printf 'remote advance\n' >> "$WORK/diverged-clone/AGENTS.md"
git -C "$WORK/diverged-clone" add AGENTS.md
git -C "$WORK/diverged-clone" commit -q -m "remote advance"
git -C "$WORK/diverged-clone" push -q origin main
remote_head="$(git -C "$WORK/devbox-global-origin.git" rev-parse refs/heads/main)"
run_update --force --json >"$WORK/out-diverged.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="failed" and "push failed: devbox-global" in d["detail"], d' "$WORK/out-diverged.json" && ok "a diverged remote fails the run naming the failed push" || bad "a diverged remote fails the run naming the failed push"
[[ "$(commit_count "$WORK/devbox-global")" == 2 ]] && ok "the local commit is retained after a refused push" || bad "the local commit is retained after a refused push"
[[ "$(git -C "$WORK/devbox-global-origin.git" rev-parse refs/heads/main)" == "$remote_head" ]] && ok "the diverged remote is left untouched by the refused push" || bad "the diverged remote is left untouched by the refused push"

# -- a repo with no origin remote is push-skipped, not failed ---------------
make_repos
git -C "$WORK/devbox-global" remote remove origin
git -C "$WORK/nix-config" remote remove origin
run_update --force --json >"$WORK/out-no-origin.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated" and "push skipped: devbox-global (no origin remote)" in d["detail"] and "push skipped: nix-config (no origin remote)" in d["detail"], d' "$WORK/out-no-origin.json" && ok "no origin remote skips the push and the run continues" || bad "no origin remote skips the push and the run continues"
[[ "$(commit_count "$WORK/devbox-global")" == 2 && "$(commit_count "$WORK/nix-config")" == 2 ]] && ok "both repos still commit without an origin" || bad "both repos still commit without an origin"

# -- commits left ahead by a failed push are retried on the next run --------
make_repos
printf 'ahead\n' > "$WORK/devbox-global/LOCAL_AHEAD"
git -C "$WORK/devbox-global" add LOCAL_AHEAD
git -C "$WORK/devbox-global" commit -q --no-verify -m "local ahead"
ahead_sha="$(git -C "$WORK/devbox-global" rev-parse HEAD)"
printf '# local edit\n' >> "$WORK/nix-config/flake.nix"   # keep this to the devbox retry
FAKE_NO_CHANGES=1 run_update --force --json >"$WORK/out-push-retry.json" 2>/dev/null || true
python3 -c 'import json,re,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated" and re.search(r"devbox-global:[0-9a-f]+ pushed", d["detail"]), d' "$WORK/out-push-retry.json" && ok "an ahead devbox-global is pushed even with no new update" || bad "an ahead devbox-global is pushed even with no new update"
[[ "$(git -C "$WORK/devbox-global-origin.git" rev-parse refs/heads/main)" == "$ahead_sha" ]] && ok "the retry advances the devbox-global remote" || bad "the retry advances the devbox-global remote"

make_repos
printf 'ahead\n' > "$WORK/nix-config/LOCAL_AHEAD"
git -C "$WORK/nix-config" add LOCAL_AHEAD
git -C "$WORK/nix-config" commit -q -m "local ahead"
ahead_sha="$(git -C "$WORK/nix-config" rev-parse HEAD)"
FAKE_NO_CHANGES=1 FAKE_NIX_NO_CHANGE=1 run_update --force --json >"$WORK/out-push-retry-nix.json" 2>/dev/null || true
python3 -c 'import json,re,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated" and re.search(r"nix-config:[0-9a-f]+ pushed", d["detail"]), d' "$WORK/out-push-retry-nix.json" && ok "an ahead nix-config is pushed even with no new update" || bad "an ahead nix-config is pushed even with no new update"
[[ "$(git -C "$WORK/nix-config-origin.git" rev-parse refs/heads/main)" == "$ahead_sha" ]] && ok "the retry advances the nix-config remote" || bad "the retry advances the nix-config remote"

# -- a detached HEAD fails the push cleanly and keeps the commit ------------
make_repos
git -C "$WORK/devbox-global" checkout -q --detach HEAD
remote_head="$(git -C "$WORK/devbox-global-origin.git" rev-parse refs/heads/main)"
run_update --force --json >"$WORK/out-detached.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="failed" and "push failed: devbox-global" in d["detail"], d' "$WORK/out-detached.json" && ok "a detached HEAD fails the push cleanly" || bad "a detached HEAD fails the push cleanly"
[[ "$(commit_count "$WORK/devbox-global")" == 2 ]] && ok "the local commit is retained after a detached push failure" || bad "the local commit is retained after a detached push failure"
[[ "$(git -C "$WORK/devbox-global-origin.git" rev-parse refs/heads/main)" == "$remote_head" ]] && ok "a detached HEAD push never touches the remote" || bad "a detached HEAD push never touches the remote"

# -- a bogus inherited git identity never reaches a commit ----------------
make_repos
GIT_AUTHOR_NAME=--global GIT_AUTHOR_EMAIL='<--global>' GIT_COMMITTER_NAME=--global GIT_COMMITTER_EMAIL='<--global>' run_update --force --json >"$WORK/out-bogus-identity.json" 2>/dev/null || true
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["phase"]=="updated", d' "$WORK/out-bogus-identity.json" && ok "a run with a bogus inherited identity still updates" || bad "a run with a bogus inherited identity still updates"
identity="$(git -C "$WORK/devbox-global" log -1 --format='%an %ae %cn %ce')"
[[ "$identity" != "--global <--global> --global <--global>" ]] && ok "the commit does not carry the bogus inherited identity" || bad "the commit does not carry the bogus inherited identity"
[[ "$identity" == "test test@example.invalid test test@example.invalid" ]] && ok "the commit uses the repo-configured test identity" || bad "the commit uses the repo-configured test identity"

if (( failures > 0 )); then
    printf '%d system-update test(s) failed\n' "$failures" >&2
    exit 1
fi
printf 'all system-update tests passed\n'
