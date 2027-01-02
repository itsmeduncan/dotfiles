#!/bin/bash
# Homebrew bootstrap + Brewfile sync.
# shellcheck source=lib/_common.sh
. "$DOTFILES_DIR/lib/_common.sh"

# Pinned Homebrew installer script (commit on Homebrew/install main) and its
# SHA-256. Update both together when refreshing.
HOMEBREW_INSTALL_COMMIT="505b0489423fa7403b36f1e9e2f491586e2a54e5"
HOMEBREW_INSTALL_SHA256="1a3e980f037257256f665a6dd3a67091d6f760e62459ea73c1bbd2e454c6530b"

brew_run() {
  if [ "$(uname)" != "Darwin" ]; then
    ok "not macOS — skipping Homebrew/Brewfile"
    return 0
  fi

  # Install Homebrew itself if missing.
  if ! command -v brew &>/dev/null; then
    if [ "${CHECK_MODE:-0}" = "1" ]; then
      warn "Homebrew not installed"
      return 0
    fi
    log "Installing Homebrew..."
    if [ "${DRY_RUN:-0}" = "1" ]; then
      would "install Homebrew (install.sh @ ${HOMEBREW_INSTALL_COMMIT:0:12})"
    else
      local hb_script hb_rc
      hb_script="$(mktemp)"
      if ! download_checked \
        "https://raw.githubusercontent.com/Homebrew/install/$HOMEBREW_INSTALL_COMMIT/install.sh" \
        "$HOMEBREW_INSTALL_SHA256" "$hb_script"; then
        rm -f "$hb_script"
        warn "Homebrew install script failed download or checksum; refusing to run it. Install from https://brew.sh"
        return 0
      fi
      if /bin/bash "$hb_script"; then hb_rc=0; else hb_rc=1; fi
      rm -f "$hb_script"
      if [ "$hb_rc" -ne 0 ]; then
        warn "Homebrew install failed; install it from https://brew.sh and rerun ./install.sh"
        return 0
      fi
    fi
  fi

  # Put brew on PATH: /opt/homebrew on Apple Silicon, /usr/local on Intel.
  local brew_bin="" candidate
  for candidate in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$candidate" ]; then
      brew_bin="$candidate"
      break
    fi
  done
  if [ -n "$brew_bin" ]; then
    # shellcheck disable=SC1091
    eval "$("$brew_bin" shellenv)"
  fi

  local file="$DOTFILES_DIR/Brewfile"

  # --no-upgrade: "satisfied" means installed. Without it, an outdated formula
  # counted as drift, and every install run upgraded everything (and restarted
  # postgresql@18 through restart_service: :changed).
  if [ "${CHECK_MODE:-0}" = "1" ]; then
    if brew bundle check --no-upgrade --file="$file" &>/dev/null; then
      ok "Brewfile satisfied"
    else
      warn "Brewfile drift — run 'brew bundle install --file=Brewfile'"
    fi
    return 0
  fi

  # --upgrade: upgrade every Brewfile entry, then offer to remove packages no
  # longer declared. `brew bundle install` upgrades by default; cleanup prompts
  # unless --force. Upgrades can restart services (postgresql@18).
  if [ "${UPGRADE:-0}" = "1" ]; then
    if [ "${DRY_RUN:-0}" = "1" ]; then
      would "brew update"
      would "brew bundle install --file=$file (upgrade outdated packages)"
      if [ "${PRUNE:-0}" = "1" ]; then
        would "brew bundle cleanup --force --file=$file"
      else
        would "brew bundle cleanup --file=$file (terminal only; otherwise skipped)"
      fi
      return 0
    fi
    log "Updating Homebrew and upgrading Brewfile packages..."
    if ! brew update; then
      warn "brew update failed; continuing with the existing index"
    fi
    if ! brew bundle install --file="$file"; then
      warn "brew bundle install reported errors; continuing"
    fi
    if [ "${PRUNE:-0}" = "1" ]; then
      if ! brew bundle cleanup --force --file="$file"; then
        warn "brew bundle cleanup --force failed; check the output above"
      fi
    elif [ -t 0 ]; then
      if ! brew bundle cleanup --file="$file"; then
        log "brew bundle cleanup skipped or declined"
      fi
    else
      log "brew bundle cleanup skipped: no terminal. Rerun in a terminal, or use --prune to remove packages without prompting."
    fi
    return 0
  fi

  # Skip the install pass entirely when Brewfile is already satisfied —
  # `brew bundle check` is ~1s, `brew bundle install` is ~5s + network even
  # in the no-op case. Saves repeated work on re-runs.
  if brew bundle check --no-upgrade --file="$file" &>/dev/null; then
    ok "Brewfile already satisfied — skipping install"
    return 0
  fi

  log "Syncing Brewfile..."
  if [ "${DRY_RUN:-0}" = "1" ]; then
    would "brew bundle install --no-upgrade --file=$file"
  else
    if ! brew bundle install --no-upgrade --file="$file"; then
      warn "brew bundle install reported errors; continuing"
    fi
  fi
}
