#!/bin/bash
# Behavior tests for install.sh and its phases. Runs in throwaway HOMEs with
# stubs, so it does not touch the real system and runs in Tier-1 CI. Adds no
# network calls. Run: bash lib/test-install.sh
# shellcheck disable=SC2016,SC2030,SC2031,SC2034
set -u

DOTFILES_DIR="$(cd "$(dirname "$0")/.." && pwd)"
export DOTFILES_DIR
export DOTFILES_CI=0
REPO_DIR="$DOTFILES_DIR"
FAILS=0
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass() { printf 'ok   %s\n' "$1"; }
fail() {
  printf 'FAIL %s\n' "$1"
  FAILS=$((FAILS + 1))
}
expect() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

# Portable file mode (macOS stat has no -c) and SHA-256 helper.
mode_of() { perl -e 'printf "%o", (stat shift)[2] & 07777' "$1"; }
file_sha() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    sha256sum "$1" | awk '{print $1}'
  fi
}

# --- install.sh flags ----------------------------------------------------------
out="$("$REPO_DIR/install.sh" --help)"
expect "help lists --upgrade" '[[ "$out" == *"--upgrade"* ]]'
expect "help lists --prune" '[[ "$out" == *"--prune"* ]]'

run_rc() { # run_rc <want> <name> <cmd...>
  local want="$1" name="$2" rc
  shift 2
  "$@" >/dev/null 2>&1
  rc=$?
  expect "$name" '[ "$rc" = '"$want"' ]'
}
run_rc 64 "unknown flag exits 64" "$REPO_DIR/install.sh" --bogus
run_rc 64 "unknown phase exits 64" "$REPO_DIR/install.sh" --only=bogus
run_rc 64 "empty --only exits 64" "$REPO_DIR/install.sh" --only=
run_rc 64 "empty --skip exits 64" "$REPO_DIR/install.sh" --skip=
run_rc 64 "--only with --skip exits 64" "$REPO_DIR/install.sh" --only=symlinks --skip=brew
run_rc 64 "--upgrade with --check exits 64" "$REPO_DIR/install.sh" --upgrade --check
run_rc 64 "--upgrade with --snapshot exits 64" "$REPO_DIR/install.sh" --upgrade --snapshot
run_rc 64 "--prune without --upgrade exits 64" "$REPO_DIR/install.sh" --prune --only=brew

FH="$TMP/hflags"
mkdir -p "$FH"
out="$(HOME="$FH" "$REPO_DIR/install.sh" --dry-run --only='symlinks, mise' 2>&1)"
expect "spaced --only runs both phases" '[[ "$out" == *"▸ phase: symlinks"* && "$out" == *"▸ phase: mise"* ]]'
expect "spaced --only skips other phases" '[[ "$out" != *"▸ phase: brew"* ]]'
out="$(HOME="$FH" "$REPO_DIR/install.sh" --dry-run --only=symlinks --only=agents 2>&1)"
expect "repeated --only merges phases" '[[ "$out" == *"▸ phase: symlinks"* && "$out" == *"▸ phase: agents"* ]]'

# Upgrade dry-run: brew path (uname/brew stubs so it runs on Linux too).
BS="$TMP/brewstubs"
mkdir -p "$BS"
printf '#!/bin/sh\nexit 0\n' >"$BS/brew"
printf '#!/bin/sh\necho Darwin\n' >"$BS/uname"
chmod +x "$BS/brew" "$BS/uname"
out="$(HOME="$FH" PATH="$BS:$PATH" "$REPO_DIR/install.sh" --dry-run --upgrade --only=brew 2>&1)"
expect "upgrade dry-run previews brew update" '[[ "$out" == *"would: brew update"* ]]'
expect "upgrade dry-run previews brew bundle install without --no-upgrade" '[[ "$out" == *"would: brew bundle install --file="* ]]'
expect "upgrade dry-run previews terminal-only cleanup" '[[ "$out" == *"would: brew bundle cleanup --file="* && "$out" != *"cleanup --force"* ]]'
expect "upgrade dry-run refreshes snapshot" '[[ "$out" == *"would: write "*"bootstrap-state.snapshot"* ]]'
out="$(HOME="$FH" PATH="$BS:$PATH" "$REPO_DIR/install.sh" --dry-run --upgrade --prune --only=brew 2>&1)"
expect "--prune previews brew cleanup --force" '[[ "$out" == *"would: brew bundle cleanup --force --file="* ]]'

# Upgrade dry-run: mise path (fake pinned mise in a throwaway HOME).
MH="$TMP/hmise"
mkdir -p "$MH/.local/bin" "$MH/.cache"
MISE_VERSION_PIN="$(sed -n 's/^MISE_VERSION="\(.*\)"/\1/p' "$REPO_DIR/lib/mise.sh")"
cat >"$MH/.local/bin/mise" <<EOF
#!/bin/sh
case "\$1" in
  --version) echo "$MISE_VERSION_PIN" ;;
  *) exit 0 ;;
esac
EOF
chmod +x "$MH/.local/bin/mise"
out="$(HOME="$MH" PATH="$BS:$PATH" "$REPO_DIR/install.sh" --dry-run --upgrade --only=mise 2>&1)"
expect "upgrade dry-run previews mise upgrade" '[[ "$out" == *"would: mise upgrade --bump --prune"* ]]'
expect "upgrade dry-run previews mise install" '[[ "$out" == *"would: mise install"* ]]'
expect "upgrade dry-run previews terminal-only mise prune" '[[ "$out" == *"would: mise prune (terminal only"* ]]'
expect "upgrade dry-run previews sync-tool-versions" '[[ "$out" == *"would: bin/sync-tool-versions"* ]]'
expect "upgrade dry-run previews snapshot write for mise" '[[ "$out" == *"would: write "*"bootstrap-state.snapshot"* ]]'

# --- link() and sha256_of() ----------------------------------------------------
L="$TMP/link"
mkdir -p "$L/src" "$L/home"
printf 'source\n' >"$L/src/file"
printf 'old\n' >"$L/home/real"

out="$(
  . "$REPO_DIR/lib/_common.sh"
  link "$L/src/file" "$L/home/link" 2>&1
  echo "WARN_COUNT=$WARN_COUNT"
)"
expect "link creates a symlink" '[ -L "$L/home/link" ] && [ "$(readlink "$L/home/link")" = "$L/src/file" ]'
expect "link install does not warn" '[[ "$out" == *"WARN_COUNT=0"* ]]'

out="$(
  . "$REPO_DIR/lib/_common.sh"
  link "$L/src/file" "$L/home/real"
)"
expect "link backs up a real file" '[ -L "$L/home/real" ]'
backup="$(find "$L/home" -maxdepth 1 -name 'real.pre-dotfiles.*' | head -1)"
expect "backup keeps old content" '[ -n "$backup" ] && [ "$(cat "$backup")" = old ]'
expect "backup is private (0600)" '[ -n "$backup" ] && [ "$(mode_of "$backup")" = 600 ]'

out="$(
  . "$REPO_DIR/lib/_common.sh"
  link "$L/src/missing" "$L/home/no-link" 2>&1
  echo "WARN_COUNT=$WARN_COUNT"
)"
expect "missing source is not linked" '[ ! -L "$L/home/no-link" ]'
expect "missing source warns" '[[ "$out" == *"link source missing:"* && "$out" == *"WARN_COUNT=1"* ]]'

out="$(
  CHECK_MODE=1
  DRY_RUN=0
  . "$REPO_DIR/lib/_common.sh"
  link "$L/src/file" "$L/home/link" 2>&1
  echo "WARN_COUNT=$WARN_COUNT"
)"
expect "check mode OK link" '[[ "$out" == *"link OK:"* && "$out" == *"WARN_COUNT=0"* ]]'

ln -s "$L/src/gone" "$L/home/broken"
out="$(
  CHECK_MODE=1
  DRY_RUN=0
  . "$REPO_DIR/lib/_common.sh"
  link "$L/src/gone" "$L/home/broken" 2>&1
  echo "WARN_COUNT=$WARN_COUNT"
)"
expect "check mode flags BROKEN link" '[[ "$out" == *"link BROKEN:"* && "$out" == *"WARN_COUNT=1"* ]]'
rm "$L/home/broken"

out="$(
  CHECK_MODE=1
  DRY_RUN=0
  . "$REPO_DIR/lib/_common.sh"
  link "$L/src/file" "$L/home/nonexistent" 2>&1
  echo "WARN_COUNT=$WARN_COUNT"
)"
expect "check mode flags MISSING link" '[[ "$out" == *"link MISSING:"* && "$out" == *"WARN_COUNT=1"* ]]'

out="$(
  CHECK_MODE=1
  DRY_RUN=0
  . "$REPO_DIR/lib/_common.sh"
  link "$L/src/file" "$L/home/plain" 2>&1
  echo "WARN_COUNT=$WARN_COUNT"
)"
printf 'plain\n' >"$L/home/plain"
out="$(
  CHECK_MODE=1
  DRY_RUN=0
  . "$REPO_DIR/lib/_common.sh"
  link "$L/src/file" "$L/home/plain" 2>&1
  echo "WARN_COUNT=$WARN_COUNT"
)"
expect "check mode flags DRIFT link" '[[ "$out" == *"link DRIFT:"* && "$out" == *"WARN_COUNT=1"* ]]'

printf 'untouched\n' >"$L/home/dry"
out="$(
  DRY_RUN=1
  CHECK_MODE=0
  . "$REPO_DIR/lib/_common.sh"
  link "$L/src/file" "$L/home/dry" 2>&1
)"
expect "dry-run leaves real file alone" '[ "$(cat "$L/home/dry")" = untouched ] && [ ! -L "$L/home/dry" ]'
expect "dry-run previews the move and link" '[[ "$out" == *"would: move existing"* && "$out" == *"would: ln -sfn"* ]]'

got="$(
  . "$REPO_DIR/lib/_common.sh"
  sha256_of "$L/src/file"
)"
want="$(file_sha "$L/src/file")"
expect "sha256_of hashes a file" '[ "$got" = "$want" ]'

# --- symlinks phase ------------------------------------------------------------
H="$TMP/hsym"
mkdir -p "$H/.config/ghostty" "$H/.config/nvim"
printf 'old zshrc\n' >"$H/.zshrc"
printf 'keep\n' >"$H/.config/nvim/keep"
ln -s "$REPO_DIR/editorconfig" "$H/.editorconfig"
ln -s "$REPO_DIR/config/ghostty/config" "$H/.config/ghostty/config"

HOME="$H" "$REPO_DIR/install.sh" --only=symlinks >"$TMP/sym.out" 2>&1
_rc=$?
expect "symlinks run exits 0" '[ "$_rc" = 0 ]'
expect ".editorconfig links to repo dotfile" '[ "$(readlink "$H/.editorconfig")" = "$REPO_DIR/.editorconfig" ] && [ -e "$H/.editorconfig" ]'
expect "stale ghostty link removed" '[ ! -L "$H/.config/ghostty/config" ]'
expect "home dotfile linked" '[ "$(readlink "$H/.zshrc")" = "$REPO_DIR/zshrc" ]'
zsh_backup="$(find "$H" -maxdepth 1 -name '.zshrc.pre-dotfiles.*' | head -1)"
expect "real dotfile backed up privately" '[ -n "$zsh_backup" ] && [ "$(mode_of "$zsh_backup")" = 600 ] && [ "$(cat "$zsh_backup")" = "old zshrc" ]'
nvim_backup="$(find "$H/.config" -maxdepth 1 -name 'nvim.pre-dotfiles.*' | head -1)"
expect "real directory moved aside and linked" '[ -L "$H/.config/nvim" ] && [ -n "$nvim_backup" ] && [ -f "$nvim_backup/keep" ]'
expect "directory backup is private (0700)" '[ -n "$nvim_backup" ] && [ "$(mode_of "$nvim_backup")" = 700 ]'

HOME="$H" "$REPO_DIR/install.sh" --check --only=symlinks >/dev/null 2>&1
_rc=$?
expect "symlinks check passes after install" '[ "$_rc" = 0 ]'

ln -s "$REPO_DIR/does-not-exist" "$H/.config/stale"
out="$(HOME="$H" "$REPO_DIR/install.sh" --check --only=symlinks 2>&1)"
_rc=$?
expect "check mode reports stale repo link" '[[ "$out" == *"stale link:"*"stale"* ]]'
expect "check mode exits 1 on stale link" '[ "$_rc" = 1 ]'
expect "check mode leaves stale link in place" '[ -L "$H/.config/stale" ]'
HOME="$H" "$REPO_DIR/install.sh" --only=symlinks >/dev/null 2>&1
expect "symlinks run prunes stale link" '[ ! -L "$H/.config/stale" ]'

# --- agents phase --------------------------------------------------------------
AH="$TMP/hagents"
mkdir -p "$AH"
HOME="$AH" "$REPO_DIR/install.sh" --only=agents >/dev/null 2>&1
_rc=$?
auth="$AH/.local/share/opencode/auth.json"
expect "agents run exits 0" '[ "$_rc" = 0 ]'
expect "opencode auth.json seeded 0600" '[ -f "$auth" ] && [ "$(mode_of "$auth")" = 600 ]'
expect "opencode auth dir is 0700" '[ "$(mode_of "$(dirname "$auth")")" = 700 ]'

# --- mise phase: missing mise still checks the pre-commit hook ------------------
ND="$TMP/nomise"
mkdir -p "$ND/.git" "$TMP/hnomise"
ln -s "$REPO_DIR/lib" "$ND/lib"
printf '[tools]\nnode = "1"\n' >"$ND/mise.toml"
out="$(
  export DOTFILES_DIR="$ND" HOME="$TMP/hnomise" CHECK_MODE=1
  . "$ND/lib/_common.sh"
  . "$ND/lib/mise.sh"
  mise_run 2>&1
  echo "WARN_COUNT=$WARN_COUNT"
)"
expect "check reports missing mise" '[[ "$out" == *"mise missing at"* ]]'
expect "missing mise still checks pre-commit hook" '[[ "$out" == *"pre-commit hook not installed"* ]]'

# --- runtimes phase: failures warn and do not abort under set -e ---------------
RH="$TMP/hruntime"
RB="$TMP/runbin"
mkdir -p "$RH" "$RB"
for b in sh dirname basename mktemp rm cat awk mkdir chmod sed grep; do
  p="$(command -v "$b")" && ln -sf "$p" "$RB/$b"
done
printf '#!/bin/sh\nexit 1\n' >"$RB/curl"
printf '#!/bin/sh\nexit 1\n' >"$RB/git"
chmod +x "$RB/curl" "$RB/git"
out="$(
  set -euo pipefail
  export HOME="$RH" PATH="$RB"
  unset CHECK_MODE DRY_RUN UPGRADE
  . "$REPO_DIR/lib/_common.sh"
  . "$REPO_DIR/lib/runtimes.sh"
  runtimes_run 2>&1
  echo "WARN_COUNT=$WARN_COUNT"
)"
_rc=$?
expect "runtimes phase continues under set -e" '[ "$_rc" = 0 ]'
for msg in "oh-my-zsh install failed" "rustup install failed" "tpm clone failed" "nvim not on PATH"; do
  expect "runtimes warns: $msg" '[[ "$out" == *"$msg"* ]]'
done
expect "runtimes does not warn for missing tmux" '[[ "$out" == *"tmux not on PATH; skipped tmux plugin sync"* ]]'

# --- preflight: EOF at the Xcode prompt does not abort -------------------------
PB="$TMP/prebin"
PH="$TMP/hpre"
mkdir -p "$PB" "$PH"
printf '#!/bin/sh\nif [ "$1" = "-p" ]; then exit 1; fi\nexit 0\n' >"$PB/xcode-select"
printf '#!/bin/sh\necho Darwin\n' >"$PB/uname"
chmod +x "$PB/xcode-select" "$PB/uname"
out="$(
  set -euo pipefail
  export DOTFILES_DIR HOME="$PH" PATH="$PB"
  . "$REPO_DIR/lib/_common.sh"
  . "$REPO_DIR/lib/preflight.sh"
  preflight_run </dev/null 2>&1
  echo "WARN_COUNT=$WARN_COUNT"
)"
_rc=$?
expect "preflight EOF does not abort under set -e" '[ "$_rc" = 0 ]'
expect "preflight warns when Xcode tools stay missing" '[[ "$out" == *"Xcode CLI tools still missing"* && "$out" == *"WARN_COUNT=1"* ]]'

# --- snapshot: casks, [tools] filter, set -e survival --------------------------
SD="$TMP/snap"
mkdir -p "$SD/config/nvim" "$SD/home" "$SD/lib"
ln -s "$REPO_DIR/lib/_common.sh" "$SD/lib/_common.sh"
printf '[tools]\nnode = "1.2.3"\nawscli = { version = "2.3.4", symlink_bins = "true" }\n\n[settings]\nminimum_release_age = "7d"\n' >"$SD/mise.toml"
printf 'brew "tmux"\ncask "orbstack"\n' >"$SD/Brewfile"
printf '{}\n' >"$SD/config/nvim/lazy-lock.json"
SB="$TMP/snapbin"
mkdir -p "$SB"
cat >"$SB/brew" <<'EOF'
#!/bin/sh
case "$*" in
  "bundle list --all"*) printf 'tmux\norbstack\n' ;;
  *"list --versions --formula tmux"*) printf 'tmux 3.8b\n' ;;
  *"list --versions --formula orbstack"*) exit 1 ;;
  *"list --versions --cask orbstack"*) printf 'orbstack 2.3.2,25458\n' ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$SB/brew"
out="$(
  set -euo pipefail
  export DOTFILES_DIR="$SD" HOME="$TMP/hsnap" PATH="$SB:$PATH"
  . "$SD/lib/_common.sh"
  . "$REPO_DIR/lib/snapshot.sh"
  snapshot_generate
)"
_rc=$?
expect "snapshot generate survives set -e with a cask" '[ "$_rc" = 0 ]'
expect "snapshot omits [settings] entries" '[[ "$out" != *"minimum_release_age"* ]]'
expect "snapshot keeps [tools] entries" '[[ "$out" == *"node = \"1.2.3\""* && "$out" == *"awscli"* ]]'
expect "snapshot lists cask version" '[[ "$out" == *"orbstack"*"2.3.2,25458"* ]]'
expect "snapshot lists formula version" '[[ "$out" == *"tmux"*"3.8b"* ]]'

(
  set -euo pipefail
  export DOTFILES_DIR="$SD" HOME="$TMP/hsnap" PATH="$SB:$PATH"
  . "$SD/lib/_common.sh"
  . "$REPO_DIR/lib/snapshot.sh"
  SNAPSHOT_MODE="write"
  snapshot_run >/dev/null 2>&1
  SNAPSHOT_MODE="check"
  snapshot_run >/dev/null 2>&1
)
_rc=$?
expect "snapshot write then check passes" '[ "$_rc" = 0 ]'

if [ "$FAILS" -gt 0 ]; then
  printf '%d test(s) failed\n' "$FAILS"
  exit 1
fi
echo "all install tests passed"
