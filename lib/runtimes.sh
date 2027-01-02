#!/bin/bash
# Bootstraps non-mise runtimes and editor/multiplexer plugins:
# oh-my-zsh, rustup, tmux plugin manager, Neovim plugins.
# shellcheck source=lib/_common.sh
. "$DOTFILES_DIR/lib/_common.sh"

# Pinned installer scripts and their SHA-256. Update both together when
# refreshing; an unverified script is never piped to a shell.
OH_MY_ZSH_COMMIT="632ed7fc4db05c69070e0aae261a16c0401ce89a"
OH_MY_ZSH_INSTALL_SHA256="e014bc0b327a506de7f9db0d62149b2a41495d8a4630626c026904c2afbd7d6b"
RUSTUP_COMMIT="390a7a0316bf6ff79e3509a7c021c5c15c765819"
RUSTUP_INIT_SHA256="b29d1c46eb82164b68c9ee7aea8a2d4fa4d4f648a13721eefa8c77327aac2f27"

runtimes_run() {
  # oh-my-zsh
  if [ ! -d "$HOME/.oh-my-zsh" ]; then
    if [ "${CHECK_MODE:-0}" = "1" ]; then
      warn "oh-my-zsh not installed"
    elif [ "${DRY_RUN:-0}" = "1" ]; then
      would "install oh-my-zsh (--unattended --keep-zshrc)"
    else
      log "Installing oh-my-zsh..."
      if _install_oh_my_zsh; then
        ok "oh-my-zsh installed"
      else
        warn "oh-my-zsh install failed; check the network and run ./install.sh --only=runtimes"
      fi
    fi
  else
    ok "oh-my-zsh present"
  fi

  # Rust (rustup — mise can manage rust but rustup is canonical for the
  # full toolchain including rustfmt/clippy/cross-target installs).
  if ! _rustup_present; then
    if [ "${CHECK_MODE:-0}" = "1" ]; then
      warn "rustup not installed"
    elif [ "${DRY_RUN:-0}" = "1" ]; then
      would "install rustup (sh.rustup.rs -y)"
    else
      log "Installing Rust via rustup..."
      if _install_rustup && _rustup_present; then
        ok "rustup installed"
      else
        warn "rustup install failed; check the network and run ./install.sh --only=runtimes"
      fi
    fi
  else
    ok "rustup present"
  fi

  # tmux plugin manager
  if [ ! -d "$HOME/.tmux/plugins/tpm" ]; then
    if [ "${CHECK_MODE:-0}" = "1" ]; then
      warn "tpm not installed"
    elif [ "${DRY_RUN:-0}" = "1" ]; then
      would "git clone https://github.com/tmux-plugins/tpm $HOME/.tmux/plugins/tpm"
    else
      log "Installing tpm..."
      if run "git clone tpm" git clone https://github.com/tmux-plugins/tpm \
        "$HOME/.tmux/plugins/tpm"; then
        ok "tpm installed"
      else
        warn "tpm clone failed; check the network and run ./install.sh --only=runtimes"
      fi
    fi
  else
    ok "tpm present"
  fi

  # tmux plugin install (headless). Skip if every plugin declared in
  # tmux.conf already has a directory under ~/.tmux/plugins — `install_plugins`
  # would otherwise re-clone-or-noop every install run (cheap but noisy).
  # On Linux tmux is not managed by this repo; skip cleanly when it is absent.
  if ! command -v tmux &>/dev/null; then
    log "tmux not on PATH; skipped tmux plugin sync"
  elif [ -f "$HOME/.tmux/plugins/tpm/bin/install_plugins" ] \
    && [ "${CHECK_MODE:-0}" != "1" ]; then
    if _tmux_plugins_satisfied; then
      ok "tmux plugins satisfied"
    elif [ "${DRY_RUN:-0}" = "1" ]; then
      would "install tmux plugins via tpm"
    else
      log "Installing tmux plugins..."
      "$HOME/.tmux/plugins/tpm/bin/install_plugins" \
        || warn "tmux plugin installation failed"
    fi
  fi

  # Neovim plugins (headless via lazy.nvim). Skip if lazy-lock.json hasn't
  # changed since the last sync — `Lazy! sync` is a 5-30s no-op when up to
  # date, and that's the common case across re-runs.
  if ! command -v nvim &>/dev/null; then
    if [ "${CHECK_MODE:-0}" = "1" ]; then
      warn "nvim not on PATH — cannot check Neovim plugin state (run 'mise install')"
    else
      warn "nvim not on PATH; skipped the Neovim plugin sync (run 'mise install', then this phase again)"
    fi
  elif [ "${CHECK_MODE:-0}" != "1" ]; then
    if _nvim_plugins_satisfied; then
      ok "nvim plugins satisfied (lazy-lock unchanged since last sync)"
    elif [ "${DRY_RUN:-0}" = "1" ]; then
      would "nvim --headless +Lazy! sync +qa"
    else
      log "Syncing Neovim plugins..."
      if nvim --headless "+Lazy! sync" +qa 2>&1; then
        _nvim_record_sync
      else
        warn "Neovim plugin installation failed"
      fi
    fi
  fi
}

_rustup_present() {
  command -v rustup &>/dev/null || [ -x "$HOME/.cargo/bin/rustup" ]
}

# Download to a temp file first: a curl failure inside `$(curl ...)` or
# `curl | sh` leaves an empty script, and `sh` exits 0 on empty input.
_install_oh_my_zsh() {
  local script rc
  script="$(mktemp)"
  if ! download_checked \
    "https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/$OH_MY_ZSH_COMMIT/tools/install.sh" \
    "$OH_MY_ZSH_INSTALL_SHA256" "$script"; then
    rm -f "$script"
    return 1
  fi
  if sh "$script" --unattended --keep-zshrc; then rc=0; else rc=1; fi
  rm -f "$script"
  [ "$rc" -eq 0 ] && [ -d "$HOME/.oh-my-zsh" ]
}

_install_rustup() {
  local script rc
  script="$(mktemp)"
  if ! download_checked \
    "https://raw.githubusercontent.com/rust-lang/rustup/$RUSTUP_COMMIT/rustup-init.sh" \
    "$RUSTUP_INIT_SHA256" "$script"; then
    rm -f "$script"
    return 1
  fi
  if sh "$script" -y; then rc=0; else rc=1; fi
  rm -f "$script"
  return "$rc"
}

# Satisfied when every `set -g @plugin 'owner/name'` in tmux.conf has a
# directory under ~/.tmux/plugins. Read from tmux.conf so the list never drifts.
_tmux_plugins_satisfied() {
  local p
  while IFS= read -r p; do
    [ -d "$HOME/.tmux/plugins/${p##*/}" ] || return 1
  done < <(sed -nE "s/^[[:space:]]*set(-option)?[[:space:]]+-g[[:space:]]+@plugin[[:space:]]+['\"]([^'\"]+)['\"].*/\\2/p" "$DOTFILES_DIR/tmux.conf")
  return 0
}

_nvim_satisfied_marker() {
  echo "$HOME/.cache/dotfiles-install/nvim-lazy-lock.sha256"
}

_nvim_plugins_satisfied() {
  local marker current
  marker="$(_nvim_satisfied_marker)"
  [ -f "$marker" ] || return 1
  current="$(sha256_of "$DOTFILES_DIR/config/nvim/lazy-lock.json" 2>/dev/null)" || true
  [ -n "$current" ] || return 1
  [ "$(cat "$marker" 2>/dev/null)" = "$current" ]
}

_nvim_record_sync() {
  local marker
  marker="$(_nvim_satisfied_marker)"
  mkdir -p "$(dirname "$marker")"
  sha256_of "$DOTFILES_DIR/config/nvim/lazy-lock.json" >"$marker" 2>/dev/null || true
}
