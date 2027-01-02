#!/bin/bash
# Preflight: things that must exist before anything else can run.
# shellcheck source=lib/_common.sh
. "$DOTFILES_DIR/lib/_common.sh"

preflight_run() {
  if [ "$(uname)" != "Darwin" ]; then
    ok "not macOS — skipping Xcode CLI tools"
    local tool
    for tool in curl git zsh; do
      if ! command -v "$tool" >/dev/null 2>&1; then
        warn "$tool not found — install it with your package manager, then rerun ./install.sh"
      fi
    done
    return 0
  fi

  if xcode-select -p &>/dev/null; then
    ok "Xcode CLI tools present"
    return 0
  fi
  if [ "${CHECK_MODE:-0}" = "1" ]; then
    warn "Xcode CLI tools not installed"
    return 0
  fi
  if [ "${DRY_RUN:-0}" = "1" ]; then
    would "xcode-select --install"
    return 0
  fi
  log "Installing Xcode Command Line Tools..."
  if ! xcode-select --install; then
    warn "xcode-select --install failed; install the Xcode CLI tools by hand, then rerun ./install.sh"
    return 0
  fi
  log "Press enter after the Xcode tools finish installing."
  read -r || true
  if xcode-select -p &>/dev/null; then
    ok "Xcode CLI tools installed"
  else
    warn "Xcode CLI tools still missing — rerun ./install.sh --only=preflight when the install finishes"
  fi
}
