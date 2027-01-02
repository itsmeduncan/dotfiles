#!/bin/bash
# Behavior tests for the git-host SSH keys in lib/ssh.sh. Runs in a throwaway
# HOME with stub gh, ssh, ssh-add, pbcopy and open; ssh-keygen is real.
# Run: bash lib/test-ssh.sh
# The expect checks are eval'd strings: they expand later, on purpose (SC2016),
# and the variables they read look unused to shellcheck (SC2034).
# shellcheck disable=SC2016,SC2034
set -u

DOTFILES_DIR="$(cd "$(dirname "$0")/.." && pwd)"
export DOTFILES_DIR
FAILS=0
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass() { printf 'ok   %s\n' "$1"; }
fail() {
  printf 'FAIL %s\n' "$1"
  FAILS=$((FAILS + 1))
}
expect() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

# Stubs log their arguments to $CALLS.
STUBS="$TMP/stubs"
CALLS="$TMP/calls"
mkdir -p "$STUBS"
stub() {
  printf '#!/bin/sh\necho "%s $*" >>"%s"\n%s\n' "$1" "$CALLS" "${2:-}" >"$STUBS/$1"
  chmod +x "$STUBS/$1"
}
stub ssh 'echo "Hi dg! You have successfully authenticated, but GitHub does not provide shell access."; exit 1'
stub ssh-add
stub pbcopy 'cat >/dev/null'
stub gh 'exit 0'
# Homebrew bash 5.3 ships `uname` and `open` as builtins, which win over PATH
# stubs. Functions take precedence over builtins, so define these two here.
uname() { echo Darwin; }
open() { printf 'open %s\n' "$*" >>"$CALLS"; }

# Each case runs in a fresh subshell with HOME and PATH set.
run_ssh() {
  (
    export HOME="$TMP/home" PATH="$STUBS:$PATH" XDG_STATE_HOME="$TMP/home/.local/state"
    export CHECK_MODE="${CHECK_MODE:-0}" DRY_RUN=0
    # install.sh runs lib/ssh.sh under these flags; STRICT=1 reproduces them.
    if [ "${STRICT:-0}" = 1 ]; then set -euo pipefail; fi
    # shellcheck source=lib/ssh.sh
    . "$DOTFILES_DIR/lib/ssh.sh"
    _ssh_interactive() { [ "${INTERACTIVE:-1}" = 1 ]; }
    if [ -n "${VERIFY_HOST:-}" ]; then
      _ssh_git_host_verify "$VERIFY_HOST"
    else
      _ssh_git_hosts
    fi
    echo "WARN_COUNT=$WARN_COUNT"
  )
}

mkdir -p "$TMP/home"
: >"$CALLS"

# 1. Check mode on a machine with no git-host keys: info only, no warnings.
out="$(CHECK_MODE=1 run_ssh 2>&1 </dev/null)"
expect "check mode without keys does not warn" '[[ $out == *"WARN_COUNT=0"* ]]'

# 2. No terminal: no prompt, no key, no warning.
out="$(INTERACTIVE=0 run_ssh 2>&1 </dev/null)"
expect "a run without a terminal makes no key" '[ ! -e "$TMP/home/.ssh/id_ed25519_github" ]'
expect "a run without a terminal does not warn" '[[ $out == *"WARN_COUNT=0"* ]]'

# 2b. A terminal whose stdin is EOF: prompts skip, no abort, no decline recorded.
out="$(STRICT=1 INTERACTIVE=1 run_ssh 2>&1 </dev/null)"
expect "EOF at a prompt does not abort under set -e" '[[ $out == *WARN_COUNT=* ]]'
expect "EOF at a prompt does not warn" '[[ $out == *"WARN_COUNT=0"* ]]'
expect "EOF at the host prompt records no decline" '[ ! -e "$TMP/home/.local/state/dotfiles/ssh-git-hosts-declined" ]'

# 3. Yes to GitHub (gh logged in), no to the rest.
out="$(printf 'y\nunencrypted\nn\nn\nn\n' | run_ssh 2>&1)"
conf="$TMP/home/.ssh/config.d/git-github.conf"
expect "makes the GitHub key" '[ -f "$TMP/home/.ssh/id_ed25519_github" ] && [ -f "$TMP/home/.ssh/id_ed25519_github.pub" ]'
expect "writes the GitHub host block" 'grep -q "IdentityFile ~/.ssh/id_ed25519_github" "$conf" && grep -q "^Host github.com$" "$conf"'
expect "the host block skips the 1Password agent" 'grep -q "IdentityAgent none" "$conf"'
expect "the host block is mode 600" '[ "$(perl -e "printf q(%o), (stat shift)[2] & 07777" "$conf")" = 600 ]'
expect "uploads the key with gh" 'grep -q "^gh ssh-key add .*id_ed25519_github.pub" "$CALLS"'
expect "verifies with ssh -T" 'grep -q "^ssh -T .*git@github.com" "$CALLS"'
expect "verify does not auto-accept an unknown host key" '! grep -q "StrictHostKeyChecking=accept-new" "$CALLS"'
expect "a verified key does not warn" '[[ $out == *"WARN_COUNT=0"* ]]'
expect "makes no key for declined hosts" '[ ! -e "$TMP/home/.ssh/id_ed25519_gitlab" ]'
expect "records the declined hosts" '[ "$(cat "$TMP/home/.local/state/dotfiles/ssh-git-hosts-declined")" = "$(printf "gitlab\ncodeberg\nbitbucket")" ]'

# 4. A second run asks nothing and changes nothing.
: >"$CALLS"
before="$(cat "$conf")"
out="$(run_ssh 2>&1 </dev/null)"
expect "a second run asks nothing" '[[ $out != *"(y/N)"* ]]'
expect "a second run calls no host" '[ ! -s "$CALLS" ]'
expect "a second run keeps the host block" '[ "$(cat "$conf")" = "$before" ]'
out="$(CHECK_MODE=1 run_ssh 2>&1 </dev/null)"
expect "check mode passes after setup" '[[ $out == *"WARN_COUNT=0"* ]]'

# 5. Check mode flags a changed host block.
echo "  Port 2222" >>"$conf"
out="$(CHECK_MODE=1 run_ssh 2>&1 </dev/null)"
expect "check mode warns on a changed host block" '[[ $out == *"WARN_COUNT=1"* ]]'
run_ssh >/dev/null 2>&1 </dev/null
expect "a normal run repairs the host block" '[ "$(cat "$conf")" = "$before" ]'

# 6. gh not logged in: copy the key and open the page instead.
rm -rf "${TMP:?}/home"
mkdir -p "$TMP/home"
: >"$CALLS"
stub gh 'exit 1'
out="$(printf 'y\nunencrypted\n\nn\nn\nn\n' | run_ssh 2>&1)"
expect "without gh login, copies the key" 'grep -q "^pbcopy" "$CALLS"'
expect "without gh login, opens the GitHub page" 'grep -q "^open https://github.com/settings/ssh/new" "$CALLS"'
expect "without gh login, does not upload" '! grep -q "^gh ssh-key add" "$CALLS"'

# 7. A failed ssh -T warns with the command to check it.
rm -rf "${TMP:?}/home"
mkdir -p "$TMP/home"
stub gh 'exit 0'
stub ssh 'echo "git@github.com: Permission denied (publickey)."; exit 255'
out="$(printf 'y\nunencrypted\nn\nn\nn\n' | run_ssh 2>&1)"
expect "a failed ssh -T warns" '[[ $out == *"WARN_COUNT=1"* ]] && [[ $out == *"ssh -T git@github.com"* ]]'

# 8. install.sh runs lib/ssh.sh under `set -euo pipefail`. A non-zero ssh -T
# must warn, not abort: ssh exits 1 on a successful GitHub login and 255 on a
# rejected key, and the bare assignment used to kill the whole install.
stub ssh 'echo "git@github.com: Permission denied (publickey)."; exit 255'
out="$(STRICT=1 VERIFY_HOST=github.com run_ssh 2>&1)"
expect "a non-zero ssh -T does not abort under set -e" '[[ $out == *WARN_COUNT* ]]'
expect "a non-zero ssh -T still warns" '[[ $out == *WARN* ]]'

if [ "$FAILS" -gt 0 ]; then
  printf '%d test(s) failed\n' "$FAILS"
  exit 1
fi
echo "all ssh tests passed"
