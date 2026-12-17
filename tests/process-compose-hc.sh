#!/usr/bin/env bash
# Offline checks for the `herdr-core` service in process-compose.yml (renamed
# from `hc`).
#
# The devbox services environment carries DEVBOX_SHELL_ENABLED=1 on every
# process it starts, so a herdr-core started there hands the flag to every
# terminal it spawns and `devbox shell` refuses to start in every project.
# devbox's inception guard only trips on the value "1", so the service puts
# DEVBOX_SHELL_ENABLED=0 in its own `environment:` — `- KEY=0` or `KEY: "0"` —
# and a command wrapper `env -u DEVBOX_SHELL_ENABLED` is accepted too. And
# `herdr-core server start` exits 0 when a core is already running (herdr's own
# transient unit still owns the socket on first boot), so the restart policy
# must be on_failure, not always.
#
# Usage: tests/process-compose-hc.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
SPEC="$REPO/process-compose.yml"

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

# Both YAML spellings of "the flag is 0": the sequence entry `KEY=0` and the
# mapping entry `KEY: "0"`.
flag_zero='DEVBOX_SHELL_ENABLED[[:space:]]*[=:][[:space:]]*["'"'"']?0([^0-9]|$)'

# A comment carries the rationale, not the contract: strip full-line and
# trailing comments so a sentence naming the flag or the command can never
# satisfy an assertion.
strip_comments() { sed -e 's/^[[:space:]]*#.*//' -e 's/[[:space:]]#.*$//'; }

process_block() {
    awk -v name="  $1:" '
        $0 == name { in_block = 1 }
        in_block && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ && $0 != name { exit }
        in_block { print }
    ' "$SPEC"
}

block="$(process_block herdr-core)"
block_body="$(printf '%s\n' "$block" | strip_comments)"
opencode_block="$(process_block opencode)"
opencode_body="$(printf '%s\n' "$opencode_block" | strip_comments)"

[ -n "$block" ] && ok "the herdr-core process is present" || bad "the herdr-core process is present"
[ -n "$opencode_block" ] && ok "the opencode process is present" || bad "the opencode process is present"

# The command is the documented subcommand, not a `serve` wrapper. It may
# be plain, or wrapped (e.g. `sh -c '...'`) so long as it ends in
# `exec herdr-core server start` — the wrapper polls
# `systemctl --user show-environment` for the graphical env, then execs.
if printf '%s\n' "$block_body" \
    | grep -qE "^[[:space:]]*command:[[:space:]]*(herdr-core server start|.*exec[[:space:]]+herdr-core[[:space:]]+server[[:space:]]+start'?)[[:space:]]*$"; then
    ok "the command is herdr-core server start"
else
    bad "the command is herdr-core server start"
fi

# The devbox flag is neutralised in the block itself: =0 in the environment, or
# the command unsets it.
if printf '%s\n' "$block_body" | grep -qE "$flag_zero"; then
    ok "the block neutralises DEVBOX_SHELL_ENABLED with =0"
elif printf '%s\n' "$block_body" | grep -qF 'env -u DEVBOX_SHELL_ENABLED'; then
    ok "the block neutralises DEVBOX_SHELL_ENABLED with env -u"
else
    bad "the block neutralises DEVBOX_SHELL_ENABLED with =0 or env -u"
fi

# SHELL is kept: it is the login shell the core spawns new terminals with.
printf '%s\n' "$block_body" | grep -qF 'SHELL=/run/current-system/sw/bin/bash' \
    && ok "the block keeps SHELL as the login shell" \
    || bad "the block keeps SHELL as the login shell"

printf '%s\n' "$block_body" | grep -qF 'is_daemon: true' \
    && ok "the herdr-core block is a daemon (is_daemon: true)" \
    || bad "the herdr-core block is a daemon (is_daemon: true)"
printf '%s\n' "$block_body" | grep -qF 'command: herdr-core server stop' \
    && ok "the herdr-core shutdown stops the core (herdr-core server stop)" \
    || bad "the herdr-core shutdown stops the core (herdr-core server stop)"

printf '%s\n' "$block_body" | grep -qF 'unset IN_NIX_SHELL DEVBOX_WD' \
    && ok "the wrapper unsets IN_NIX_SHELL and DEVBOX_WD before exec" \
    || bad "the wrapper unsets IN_NIX_SHELL and DEVBOX_WD before exec"

printf '%s\n' "$block_body" | grep -qF 'restart: "always"' \
    && ok "the herdr-core restart policy is always" \
    || bad "the herdr-core restart policy is always"
if printf '%s\n' "$block_body" | grep -qF 'restart: "on_failure"'; then
    bad "the herdr-core restart policy is not on_failure"
else
    ok "the herdr-core restart policy is not on_failure"
fi

if printf '%s\n' "$opencode_body" \
    | grep -qE "^[[:space:]]*command:[[:space:]]*opencode service start[[:space:]]*$"; then
    ok "the opencode command is opencode service start"
else
    bad "the opencode command is opencode service start"
fi
if printf '%s\n' "$opencode_body" | grep -qF 'opencode-cli'; then
    bad "the opencode block does not name opencode-cli"
else
    ok "the opencode block does not name opencode-cli"
fi
printf '%s\n' "$opencode_body" | grep -qF 'is_daemon: true' \
    && ok "the opencode block is a daemon (is_daemon: true)" \
    || bad "the opencode block is a daemon (is_daemon: true)"
printf '%s\n' "$opencode_body" | grep -qF 'command: opencode service stop' \
    && ok "the opencode shutdown stops the service (opencode service stop)" \
    || bad "the opencode shutdown stops the service (opencode service stop)"
printf '%s\n' "$opencode_body" | grep -qF 'restart: "always"' \
    && ok "the opencode restart policy is always" \
    || bad "the opencode restart policy is always"

# Every herdr-core launch in the whole spec must neutralise the flag, so a
# second service cannot reintroduce the leak. A launch is `herdr-core server
# start` or `herdr-core serve` anywhere in a command value, including a
# `command: >-` block continued over the following lines. It is neutralised when
# its command unsets the flag, or when the service owning it declares
# DEVBOX_SHELL_ENABLED=0 (either YAML form). Comments are not launches.
launches="$(awk '
    function blank(s) { return s ~ /^[ \t]*$/ }

    function indent(s,   n, i, c) {
        n = 0
        for (i = 1; i <= length(s); i++) {
            c = substr(s, i, 1)
            if (c == " ") n++
            else if (c == "\t") n += 8
            else break
        }
        return n
    }

    function flush_command() {
        if (in_command && svc != "" &&
            command_text ~ /herdr-core[ \t]+(server[ \t]+start|serve)/ &&
            command_text !~ /env[ \t]+-u[ \t]+DEVBOX_SHELL_ENABLED/)
            printf "CMD\t%s\n", svc
        in_command = 0
        command_text = ""
        command_indent = 0
    }

    {
        body = $0
        sub(/^[ \t]*#.*/, "", body)   # full-line comment
        sub(/[ \t]#.*$/, "", body)    # trailing comment
        if (blank(body)) next         # neither opens nor closes a value

        depth = indent(body)
        if (in_command && depth <= command_indent) flush_command()

        # A service key: two-space indent, bare `name:`.
        if (body ~ /^  [A-Za-z0-9_-]+:[ \t]*$/) {
            svc = body
            sub(/^[ \t]+/, "", svc)
            sub(/:.*/, "", svc)
            if (svc == "processes") svc = ""
            next
        }
        if (svc == "") next

        # `command:` opens a value that may continue over deeper lines.
        if (body ~ /^[ \t]*command:/) {
            command_indent = depth
            in_command = 1
            command_text = body
            sub(/^[ \t]*command:/, "", command_text)
            sub(/^[ \t]*[|>][-+]?[0-9]?[ \t]*$/, "", command_text)
            next
        }

        if (in_command) {
            command_text = command_text " " body
            next
        }

        if (body ~ /DEVBOX_SHELL_ENABLED[ \t]*[=:][ \t]*["\047]?0([^0-9]|$)/)
            printf "ENV\t%s\n", svc
    }

    END { flush_command() }
' "$SPEC")"

launch_services="$(printf '%s\n' "$launches" | awk -F '\t' '$1 == "CMD" { print $2 }' | sort -u)"
env_services="$(printf '%s\n' "$launches" | awk -F '\t' '$1 == "ENV" { print $2 }' | sort -u)"
unscubbed="$(comm -23 <(printf '%s\n' "$launch_services") <(printf '%s\n' "$env_services") \
    | grep -v '^$' || true)"

if [ -n "$unscubbed" ]; then
    bad "every herdr-core launch neutralises the devbox flag ($(echo $unscubbed))"
else
    ok "every herdr-core launch neutralises the devbox flag"
fi

[ "$failures" -eq 0 ]