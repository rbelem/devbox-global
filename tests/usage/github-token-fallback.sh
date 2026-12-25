#!/usr/bin/env bash
# Unit test for the git credential fallback used when the SM cache lacks
# GITHUB_TOKEN.
#
# Usage: tests/usage/github-token-fallback.sh
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

HELPERS="$WORK/git-credential-fallback.sh"
sed -n '/^# >>> git credential fallback/,/^# <<< git credential fallback/p' "$REPO/bin/system-update" > "$HELPERS"
if [[ ! -s "$HELPERS" ]]; then
    echo "FAIL: could not extract load_git_github_token from bin/system-update" >&2
    exit 1
fi
# shellcheck source=/dev/null
source "$HELPERS"

failures=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1" >&2; failures=$((failures + 1)); }

mkdir -p "$WORK/bin" "$WORK/global/.devbox/nix/profile/default/bin"
cat > "$WORK/bin/devbox" <<SH
#!/usr/bin/env bash
[[ "\$*" == "global path" ]] && printf '%s\n' "$WORK/global"
SH
chmod +x "$WORK/bin/devbox"
cat > "$WORK/global/.devbox/nix/profile/default/bin/git-credential-oauth" <<'SH'
#!/usr/bin/env bash
cat >/dev/null
printf 'username=oauth2\npassword=from-git-oauth\n'
SH
chmod +x "$WORK/global/.devbox/nix/profile/default/bin/git-credential-oauth"
cat > "$WORK/gitconfig" <<'EOF'
[credential]
    helper = oauth
EOF

got="$(PATH="$WORK/bin:$PATH" GIT_CONFIG_GLOBAL="$WORK/gitconfig" GIT_CONFIG_NOSYSTEM=1 load_git_github_token || true)"
if [[ "$got" == "from-git-oauth" ]]; then
    ok "fallback reads the token from git credential fill"
else
    bad "fallback reads the token from git credential fill"
    printf '  got: %s\n' "$got" >&2
fi

rm -rf "$WORK/global/.devbox"
if PATH="$WORK/bin:$PATH" GIT_CONFIG_GLOBAL="$WORK/gitconfig" GIT_CONFIG_NOSYSTEM=1 load_git_github_token >/dev/null 2>&1; then
    bad "fallback fails when the devbox profile is absent"
else
    ok "fallback fails when the devbox profile is absent"
fi

if (( failures > 0 )); then
    printf '%d github-token-fallback test(s) failed\n' "$failures" >&2
    exit 1
fi
printf 'all github-token-fallback tests passed\n'
