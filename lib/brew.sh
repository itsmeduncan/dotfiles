#!/bin/bash
# Homebrew bootstrap + Brewfile sync.
# shellcheck source=lib/_common.sh
. "$DOTFILES_DIR/lib/_common.sh"

brew_run() {
  # Install Homebrew itself if missing.
  if ! command -v brew &>/dev/null; then
    if [ "${CHECK_MODE:-0}" = "1" ]; then
      warn "Homebrew not installed"
      return 0
    fi
    log "Installing Homebrew..."
    if ! run "install homebrew" /bin/bash -c \
      "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"; then
      warn "Homebrew install failed; install it from https://brew.sh and rerun ./install.sh"
      return 0
    fi
  fi

  # Ensure Apple Silicon brew is on PATH.
  if [ -f /opt/homebrew/bin/brew ]; then
    # shellcheck disable=SC1091
    eval "$(/opt/homebrew/bin/brew shellenv)"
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

  # --upgrade: upgrade every Brewfile entry, then remove packages no longer
  # declared in it. `brew bundle install` upgrades by default; cleanup prompts
  # before it removes anything. Upgrades can restart services (postgresql@18).
  if [ "${UPGRADE:-0}" = "1" ]; then
    if [ "${DRY_RUN:-0}" = "1" ]; then
      would "brew update"
      would "brew bundle install --file=$file (upgrade outdated packages)"
      would "brew bundle cleanup --file=$file (prompt, then remove omitted packages)"
      return 0
    fi
    log "Updating Homebrew and upgrading Brewfile packages..."
    if ! brew update; then
      warn "brew update failed; continuing with the existing index"
    fi
    if ! brew bundle install --file="$file"; then
      warn "brew bundle install reported errors; continuing"
    fi
    if ! brew bundle cleanup --file="$file"; then
      warn "brew bundle cleanup was declined or unavailable; packages removed from the Brewfile are still installed"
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
