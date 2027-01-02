#!/bin/bash
# All symlink-into-$HOME and into ~/.config logic.
# Uses the `link()` helper from _common.sh — every call is idempotent,
# respects DRY_RUN, and reports drift under CHECK_MODE.
# shellcheck source=lib/_common.sh
. "$DOTFILES_DIR/lib/_common.sh"

# Files in repo root that get symlinked to ~/.<name>. A name that already
# starts with a dot links to ~/<name> (so `.editorconfig` → ~/.editorconfig).
_HOME_FILES=(
  .editorconfig
  bunfig.toml gemrc gitconfig gitignore gitmessage
  npmrc psqlrc tmux.conf vimrc zprofile zshrc
)

# Directories that hold links managed here. Stale repo links in these are
# removed (or reported in --check mode) by _prune_stale_repo_links.
_PRUNE_ROOTS=(
  "$HOME/.config"
  "$HOME/.ssh"
  "$HOME/.claude"
  "$HOME/.pi"
  "$HOME/.omp"
  "$HOME/.agents"
  "$HOME/.dotfiles"
  "$HOME/Library/Preferences"
)

symlinks_run() {
  _prune_stale_repo_links

  # Home-dir dotfiles
  local file dst
  for file in "${_HOME_FILES[@]}"; do
    case "$file" in
      .*) dst="$HOME/$file" ;;
      *) dst="$HOME/.$file" ;;
    esac
    link "$DOTFILES_DIR/$file" "$dst"
  done

  # ~/.dotfiles/bin (stale dir cleanup before symlinking)
  if [ -d "$HOME/.dotfiles/bin" ] && [ ! -L "$HOME/.dotfiles/bin" ]; then
    if [ "${CHECK_MODE:-0}" = "1" ]; then
      warn "\$HOME/.dotfiles/bin exists as a directory (should be a symlink)"
    else
      run "rm -rf ~/.dotfiles/bin (stale dir)" rm -rf "$HOME/.dotfiles/bin"
    fi
  fi
  link "$DOTFILES_DIR/bin" "$HOME/.dotfiles/bin"

  # ~/.config/* symlinks
  link "$DOTFILES_DIR/config/nvim" "$HOME/.config/nvim"
  link "$DOTFILES_DIR/config/yazi" "$HOME/.config/yazi"
  link "$DOTFILES_DIR/config/bat/config" "$HOME/.config/bat/config"
  link "$DOTFILES_DIR/config/uv" "$HOME/.config/uv"
  link "$DOTFILES_DIR/config/opencode/opencode.json" \
    "$HOME/.config/opencode/opencode.json"

  # pnpm config: macOS reads ~/Library/Preferences/pnpm; Linux uses the XDG
  # config dir (~/.config/pnpm/config.yaml).
  case "$(uname)" in
    Darwin)
      link "$DOTFILES_DIR/config/pnpm" "$HOME/Library/Preferences/pnpm"
      ;;
    *)
      link "$DOTFILES_DIR/config/pnpm/config.yaml" "$HOME/.config/pnpm/config.yaml"
      ;;
  esac

  # Rex key bindings: tracked only when the repo carries a config for them.
  if [ -f "$DOTFILES_DIR/config/rex/init.lua" ]; then
    link "$DOTFILES_DIR/config/rex/init.lua" "$HOME/.config/rex/init.lua"
  fi

  # Obsidian notes vault, synced via iCloud Drive (macOS only)
  _link_notes_vault
}

# Remove symlinks in the managed home directories that point into this repo
# but no longer resolve: the target was renamed or removed from the repo (for
# example the old config/ghostty/config link left when Rex replaced Ghostty).
_prune_stale_repo_links() {
  local l root
  while IFS= read -r l; do
    _handle_stale_repo_link "$l"
  done < <(find "$HOME" -maxdepth 1 -type l 2>/dev/null)
  for root in "${_PRUNE_ROOTS[@]}"; do
    [ -d "$root" ] || continue
    while IFS= read -r l; do
      _handle_stale_repo_link "$l"
    done < <(find "$root" -type l 2>/dev/null)
  done
}

_handle_stale_repo_link() {
  local l="$1" t
  t="$(readlink "$l")" || return 0
  case "$t" in
    "$DOTFILES_DIR" | "$DOTFILES_DIR"/*) ;;
    *) return 0 ;;
  esac
  # A live link resolves; only broken repo links are stale.
  [ -e "$l" ] && return 0
  if [ "${CHECK_MODE:-0}" = "1" ]; then
    warn "stale link: $l → $t (run ./install.sh --only=symlinks)"
  elif [ "${DRY_RUN:-0}" = "1" ]; then
    would "rm $l (stale link → $t)"
  else
    rm "$l"
    log "removed stale link: $l → $t"
  fi
}

# Link ~/notes to the iCloud-synced Obsidian vault.
# Unlike the repo symlinks, the target lives in iCloud (not this repo) and the
# source may hold real data — so this never clobbers a non-symlink ~/notes.
_link_notes_vault() {
  [ "$(uname)" = "Darwin" ] || return 0
  local target="$HOME/Library/Mobile Documents/com~apple~CloudDocs/notes"
  local dst="$HOME/notes"

  # Already the correct symlink — idempotent no-op.
  if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$target" ]; then
    if [ "${CHECK_MODE:-0}" = "1" ]; then ok "notes vault OK: $dst → iCloud"; fi
    return 0
  fi

  # Something else occupies ~/notes — never destroy a real data dir.
  if [ -e "$dst" ] || [ -L "$dst" ]; then
    warn "$dst is not the iCloud symlink — leaving as-is (migrate the vault manually)"
    return 0
  fi

  # iCloud vault hasn't synced to this machine yet — nothing to link.
  if [ ! -d "$target" ]; then
    # Informational, not drift: a machine without the vault (CI, a new Mac
    # before iCloud syncs) is still correctly installed.
    if [ "${CHECK_MODE:-0}" = "1" ]; then log "notes vault: iCloud folder not synced yet; skipped"; fi
    return 0
  fi

  link "$target" "$dst"
}
