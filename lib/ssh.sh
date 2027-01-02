#!/bin/bash
# SSH keys and config: the general key (~/.ssh/id_ed25519, used by the tailnet
# hosts), one key per git host, and the Include for ~/.ssh/config.d.
# Every new key gets a passphrase unless the user types "unencrypted"; on macOS
# the passphrase goes into the Keychain, so ssh does not ask for it again.
# shellcheck source=lib/_common.sh
. "$DOTFILES_DIR/lib/_common.sh"

ssh_run() {
  _ssh_key
  _ssh_tailnet_config
  _ssh_git_hosts
}

# The key prompts need a person at a terminal. The tests redefine this.
_ssh_interactive() { [ -t 0 ]; }

# _ssh_keygen <key file> <comment>: make an ed25519 key. Returns 1 on failure.
_ssh_keygen() {
  local key="$1" comment="$2" answer
  printf "Use a passphrase (recommended)? (Y/unencrypted) "
  if ! read -r answer; then return 1; fi
  [ -d "$HOME/.ssh" ] || mkdir -m 700 "$HOME/.ssh"
  if [ "$answer" = "unencrypted" ]; then
    log "Making an UNENCRYPTED key. Add a passphrase later with: ssh-keygen -p -f $key"
    ssh-keygen -q -t ed25519 -C "$comment" -N "" -f "$key" || return 1
    return 0
  fi
  log "ssh-keygen asks for the passphrase below."
  ssh-keygen -q -t ed25519 -C "$comment" -f "$key" || return 1
  # Store the passphrase in the Keychain (UseKeychain reads it back).
  if [ "$(uname)" = "Darwin" ]; then
    ssh-add --apple-use-keychain "$key" || true
  fi
}

_ssh_key_comment() {
  printf '%s %s@%s' "$(git config user.email 2>/dev/null || id -un)" "$1" "$(hostname -s)"
}

# Tailnet host settings (on-disk key, connection reuse) live in the repo as
# ssh/tailnet.conf. ~/.ssh/config stays untracked — this repo is public and that
# file holds host IPs — and only gains the Include line, at the top: ssh keeps
# the first value per keyword, so the include must precede any `Host *`.
_SSH_INCLUDE='Include ~/.ssh/config.d/*.conf'
# Any existing Include of config.d counts, whatever its exact spelling.
_SSH_INCLUDE_RE='^[[:space:]]*Include[[:space:]]+(~/\.ssh/)?config\.d/\*(\.conf)?[[:space:]]*$'

_ssh_tailnet_config() {
  local cfg="$HOME/.ssh/config"
  # ssh refuses keys and configs in a group- or world-readable ~/.ssh.
  if [ "${CHECK_MODE:-0}" != "1" ] && [ "${DRY_RUN:-0}" != "1" ]; then
    [ -d "$HOME/.ssh" ] || mkdir -m 700 "$HOME/.ssh"
    [ -d "$HOME/.ssh/config.d" ] || mkdir -m 700 "$HOME/.ssh/config.d"
  fi
  link "$DOTFILES_DIR/ssh/tailnet.conf" "$HOME/.ssh/config.d/tailnet.conf"
  # The tailnet's host names are private: a machine-local overlay file tags
  # them for tailnet.conf. The 00- prefix sorts it before tailnet.conf.
  local hosts="${DOTFILES_LOCAL:-$HOME/.config/dotfiles-local}/ssh/tailnet-hosts.conf"
  [ -f "$hosts" ] && link "$hosts" "$HOME/.ssh/config.d/00-tailnet-hosts.conf"
  # A symlinked ~/.ssh/config: edit the file it points to, keep the link.
  [ -L "$cfg" ] && cfg="$(readlink -f "$cfg")"

  if [ -f "$cfg" ] && grep -qE "$_SSH_INCLUDE_RE" "$cfg"; then
    if [ "${CHECK_MODE:-0}" = "1" ]; then ok "ssh config includes config.d"; fi
    return 0
  fi
  if [ "${CHECK_MODE:-0}" = "1" ]; then
    warn "$HOME/.ssh/config lacks '$_SSH_INCLUDE' (run ./install.sh --only=ssh)"
    return 0
  fi
  if [ "${DRY_RUN:-0}" = "1" ]; then
    would "prepend '$_SSH_INCLUDE' to ~/.ssh/config"
    return 0
  fi

  local tmp
  tmp="$(mktemp "$(dirname "$cfg")/config.XXXXXX")"
  {
    printf '%s\n\n' "$_SSH_INCLUDE"
    [ -f "$cfg" ] && cat "$cfg"
  } >"$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$cfg"
  ok "ssh config now includes ~/.ssh/config.d"
}

# The general key. The tailnet hosts use it (ssh/tailnet.conf).
_ssh_key() {
  local key="$HOME/.ssh/id_ed25519"
  if [ -f "$key" ]; then
    ok "SSH key present"
    return 0
  fi
  if [ "${CHECK_MODE:-0}" = "1" ]; then
    warn "no SSH key at $key"
    return 0
  fi
  if [ "${DRY_RUN:-0}" = "1" ]; then
    would "prompt for SSH key generation"
    return 0
  fi
  if ! _ssh_interactive; then
    log "No SSH key at $key. To make one, run ./install.sh --only=ssh in a terminal."
    return 0
  fi

  local answer
  printf "No SSH key found. Generate one? (y/N) "
  if ! read -r answer; then
    log "No answer; skipping SSH key generation."
    return 0
  fi
  case "$answer" in
    y | Y) ;;
    *)
      log "Skipping SSH key generation."
      return 0
      ;;
  esac
  if _ssh_keygen "$key" "$(_ssh_key_comment ssh)"; then
    ok "made $key"
  else
    warn "ssh-keygen failed for $key"
  fi
}

# --- Git hosts ---------------------------------------------------------------
# One key per git host (~/.ssh/id_ed25519_<name>), so one host's key can be
# revoked alone. Each key gets ~/.ssh/config.d/git-<name>.conf, which the
# Include above reads before any `Host *`: the host uses its on-disk key, never
# the 1Password agent, which locks mid-session.
_SSH_GIT_HOSTS="github gitlab codeberg bitbucket"
# Hosts the user said no to. They are not offered again.
_SSH_DECLINED="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/ssh-git-hosts-declined"

_ssh_git_host_addr() {
  case "$1" in
    github) echo github.com ;;
    gitlab) echo gitlab.com ;;
    codeberg) echo codeberg.org ;;
    bitbucket) echo bitbucket.org ;;
  esac
}

# The page where a person adds a public key by hand.
_ssh_git_host_page() {
  case "$1" in
    github) echo https://github.com/settings/ssh/new ;;
    gitlab) echo https://gitlab.com/-/user_settings/ssh_keys ;;
    codeberg) echo https://codeberg.org/user/settings/keys ;;
    bitbucket) echo https://bitbucket.org/account/settings/ssh-keys/ ;;
  esac
}

_ssh_git_hosts() {
  local name
  for name in $_SSH_GIT_HOSTS; do
    _ssh_git_host "$name"
  done
}

_ssh_git_host() {
  local name="$1" host key
  host="$(_ssh_git_host_addr "$name")"
  key="$HOME/.ssh/id_ed25519_$name"

  if [ -f "$key" ]; then
    _ssh_git_host_conf "$name" "$host"
    return 0
  fi
  if [ -f "$_SSH_DECLINED" ] && grep -qx "$name" "$_SSH_DECLINED"; then
    return 0
  fi
  if [ "${CHECK_MODE:-0}" = "1" ]; then
    log "no SSH key for $host (to make one, run ./install.sh --only=ssh)"
    return 0
  fi
  if [ "${DRY_RUN:-0}" = "1" ]; then
    would "offer an SSH key for $host"
    return 0
  fi
  if ! _ssh_interactive; then
    log "no SSH key for $host (to make one, run ./install.sh --only=ssh in a terminal)"
    return 0
  fi

  local answer
  printf "Make an SSH key for %s? (y/N) " "$host"
  if ! read -r answer; then
    log "No answer for $host; skipping (not recorded as declined)."
    return 0
  fi
  case "$answer" in
    y | Y) ;;
    *)
      mkdir -p "$(dirname "$_SSH_DECLINED")"
      echo "$name" >>"$_SSH_DECLINED"
      log "Not offering $host again. To be asked again, delete '$name' from $_SSH_DECLINED."
      return 0
      ;;
  esac

  if ! _ssh_keygen "$key" "$(_ssh_key_comment "$name")"; then
    warn "ssh-keygen failed for $host"
    return 0
  fi
  _ssh_git_host_conf "$name" "$host"
  _ssh_git_host_register "$name" "$host" "$key.pub"
  _ssh_git_host_verify "$host"
}

_ssh_git_host_block() {
  local name="$1" host="$2"
  cat <<EOF
# Written by the dotfiles ssh phase (lib/ssh.sh). To rewrite it, run
# ./install.sh --only=ssh.
Host $host
  User git
  IdentityFile ~/.ssh/id_ed25519_$name
  IdentitiesOnly yes
  IdentityAgent none
  IgnoreUnknown UseKeychain
  UseKeychain yes
EOF
}

_ssh_git_host_conf() {
  local name="$1" host="$2" conf want
  conf="$HOME/.ssh/config.d/git-$name.conf"
  want="$(_ssh_git_host_block "$name" "$host")"
  if [ -f "$conf" ] && [ "$(cat "$conf")" = "$want" ]; then
    if [ "${CHECK_MODE:-0}" = "1" ]; then ok "SSH key and config for $host"; fi
    return 0
  fi
  if [ "${CHECK_MODE:-0}" = "1" ]; then
    warn "$conf is missing or changed (run ./install.sh --only=ssh)"
    return 0
  fi
  if [ "${DRY_RUN:-0}" = "1" ]; then
    would "write $conf"
    return 0
  fi
  [ -d "$HOME/.ssh/config.d" ] || mkdir -m 700 "$HOME/.ssh/config.d"
  printf '%s\n' "$want" >"$conf"
  chmod 600 "$conf"
  ok "wrote $conf"
}

# Upload the public key with the host's CLI when it is logged in. Otherwise
# copy the key and open the host's page.
_ssh_git_host_register() {
  local name="$1" host="$2" pub="$3" title
  title="$(hostname -s) (dotfiles)"
  case "$name" in
    github)
      if command -v gh >/dev/null 2>&1 && gh auth status -h github.com >/dev/null 2>&1; then
        if gh ssh-key add "$pub" --title "$title" --type authentication; then
          ok "added the key to GitHub"
          return 0
        fi
        log "gh could not add the key. To let it, run: gh auth refresh -h github.com -s admin:public_key"
      fi
      ;;
    gitlab)
      if command -v glab >/dev/null 2>&1 && glab auth status >/dev/null 2>&1; then
        if glab ssh-key add "$pub" --title "$title"; then
          ok "added the key to GitLab"
          return 0
        fi
        log "glab could not add the key."
      fi
      ;;
  esac
  _ssh_git_host_paste "$host" "$pub" "$(_ssh_git_host_page "$name")"
}

_ssh_git_host_paste() {
  local host="$1" pub="$2" page="$3" answer
  if command -v pbcopy >/dev/null 2>&1; then
    pbcopy <"$pub"
    log "Copied the public key for $host to the clipboard."
  else
    log "Public key for $host: $(cat "$pub")"
  fi
  if [ "$(uname)" = "Darwin" ] && command -v open >/dev/null 2>&1; then
    open "$page" || true
  fi
  printf "Paste the key at %s, then press Enter. " "$page"
  read -r answer || true
}

_ssh_git_host_verify() {
  local host="$1" out
  # `|| true` is load-bearing: ssh exits 1 when the host prints its "you are
  # authenticated, no shell access" banner, so a bare assignment would trip
  # install.sh's `set -e` and abort a successful install. Several hosts also
  # exit 255 on a rejected key, which must warn, not abort.
  # Keep ssh's default host-key check (ask on first contact); never auto-accept.
  out="$(ssh -T -o ConnectTimeout=10 "git@$host" 2>&1)" || true
  if printf '%s' "$out" | grep -qiE 'successfully authenticated|welcome to gitlab|authenticated via'; then
    ok "ssh git@$host works"
  else
    warn "ssh git@$host did not authenticate: $(printf '%s' "$out" | tail -1). To check it, run: ssh -T git@$host"
  fi
}
