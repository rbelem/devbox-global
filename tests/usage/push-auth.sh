#!/usr/bin/env bash
# Unit tests for the GitHub push credential configuration in bin/system-update.
#
# The unattended environment lacks the devbox global credential helpers, so a
# GitHub HTTPS push must clear the inherited helper list and authenticate with
# gh's helper using the refreshed GH_TOKEN.
#
# Usage: tests/usage/push-auth.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

HELPERS="$WORK/push-auth-helpers.sh"
sed -n '/^# >>> push auth args/,/^# <<< push auth args/p' "$REPO/bin/system-update" > "$HELPERS"
if [[ ! -s "$HELPERS" ]]; then
    echo "FAIL: could not extract push_auth_args from bin/system-update" >&2
    exit 1
fi
# shellcheck source=/dev/null
source "$HELPERS"

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

mapfile -t args < <(push_auth_args "https://github.com/rbelem/devbox-global.git")
expected=(-c "credential.helper=" -c "credential.https://github.com.helper=" -c "credential.https://github.com.helper=!gh auth git-credential")
if [[ "${args[*]}" == "${expected[*]}" && ${#args[@]} -eq ${#expected[@]} ]]; then
    ok "GitHub HTTPS remotes get the gh credential helper"
else
    bad "GitHub HTTPS remotes get the gh credential helper"
    printf '  got: %s\n' "${args[*]}" >&2
fi

mapfile -t local_args < <(push_auth_args "/tmp/origin.git")
if (( ${#local_args[@]} == 0 )); then
    ok "local-path remotes keep the default credential path"
else
    bad "local-path remotes keep the default credential path"
    printf '  got: %s\n' "${local_args[*]}" >&2
fi

mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'SH'
#!/usr/bin/env bash
if [[ "$*" == "auth git-credential get" ]]; then
    cat >/dev/null
    printf 'username=x-access-token\npassword=%s\n' "${GH_TOKEN:-}"
    exit 0
fi
exit 1
SH
chmod +x "$WORK/bin/gh"

if fill="$(printf 'protocol=https\nhost=github.com\n\n' |
    PATH="$WORK/bin:$PATH" GH_TOKEN=test-token GIT_TERMINAL_PROMPT=0 \
    GIT_ASKPASS=/bin/false git "${args[@]}" credential fill 2>"$WORK/err.txt")" &&
   grep -qx 'username=x-access-token' <<<"$fill" &&
   grep -qx 'password=test-token' <<<"$fill" &&
   [[ ! -s "$WORK/err.txt" ]]; then
    ok "the gh helper supplies the token without touching inherited helpers"
else
    bad "the gh helper supplies the token without touching inherited helpers"
    printf '%s\n' "$fill" >&2
    cat "$WORK/err.txt" >&2
fi

if (( failures > 0 )); then
    printf '%d push-auth test(s) failed\n' "$failures" >&2
    exit 1
fi
printf 'all push-auth tests passed\n'
