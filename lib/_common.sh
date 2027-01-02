#!/bin/bash
# Shared helpers for install.sh modules.
# Sourced by every lib/*.sh — never executed directly.
#
# Provides:
#   log/warn/ok/err   — structured stderr logging
#   would             — print a "[DRY]" preview line and return 0
#   run               — execute a command unless DRY_RUN=1
#   link              — idempotent symlink with parent dir creation
#   check             — append to CHECK_REPORT array (for --check mode)
#
# Globals consumed:
#   DRY_RUN     — if "1", mutating commands are previewed not executed
#   CHECK_MODE  — if "1", install runs as a read-only audit
#   DOTFILES_DIR — repo root (exported by install.sh)

# Colors only when stderr is a TTY.
if [ -t 2 ]; then
  _C_DIM=$'\033[2m'
  _C_RED=$'\033[31m'
  _C_YEL=$'\033[33m'
  _C_GRN=$'\033[32m'
  _C_CYN=$'\033[36m'
  _C_RST=$'\033[0m'
else
  _C_DIM=""
  _C_RED=""
  _C_YEL=""
  _C_GRN=""
  _C_CYN=""
  _C_RST=""
fi

log() { printf "%s[INFO]%s %s\n" "$_C_CYN" "$_C_RST" "$*" >&2; }
ok() { printf "%s[ OK ]%s %s\n" "$_C_GRN" "$_C_RST" "$*" >&2; }
# Every warning is counted: `--check` exits 1 when any phase warned, and so does
# a CI install (DOTFILES_CI=1), so drift and failed installs cannot pass green.
WARN_COUNT=${WARN_COUNT:-0}
warn() {
  WARN_COUNT=$((WARN_COUNT + 1))
  printf "%s[WARN]%s %s\n" "$_C_YEL" "$_C_RST" "$*" >&2
}
err() { printf "%s[ERR ]%s %s\n" "$_C_RED" "$_C_RST" "$*" >&2; }

would() {
  printf "%s[DRY ]%s would: %s\n" "$_C_DIM" "$_C_RST" "$*" >&2
}

# run "<description>" cmd args...
# Executes cmd unless DRY_RUN=1.
run() {
  local desc="$1"
  shift
  if [ "${DRY_RUN:-0}" = "1" ]; then
    would "$desc"
    return 0
  fi
  "$@"
}

# link <src> <dst>
# Idempotent symlink. Creates parent dir of dst. Honors DRY_RUN and CHECK_MODE.
# A real file or directory already at dst is moved aside to
# dst.pre-dotfiles.<timestamp> first: `ln -sfn` would overwrite a file, and
# would nest the link INSIDE a real directory.
link() {
  local src="$1" dst="$2"
  if [ "${CHECK_MODE:-0}" = "1" ]; then
    if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
      if [ -e "$src" ]; then
        ok "link OK: $dst → $src"
      else
        warn "link BROKEN: $dst → $src (source is missing)"
      fi
    elif [ -e "$dst" ]; then
      warn "link DRIFT: $dst exists but is not a symlink to $src"
    else
      warn "link MISSING: $dst → $src"
    fi
    return 0
  fi
  if [ ! -e "$src" ]; then
    warn "link source missing: $src (skipped $dst)"
    return 0
  fi
  if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
    return 0
  fi
  if [ -e "$dst" ] && [ ! -L "$dst" ]; then
    local backup
    backup="$dst.pre-dotfiles.$(date +%Y%m%d%H%M%S)"
    if [ "${DRY_RUN:-0}" = "1" ]; then
      would "move existing $dst to $backup"
    else
      mv "$dst" "$backup"
      # Backups may hold old secrets (settings, tokens): keep them private.
      if [ -d "$backup" ]; then
        chmod 700 "$backup" 2>/dev/null || true
      else
        chmod 600 "$backup" 2>/dev/null || true
      fi
      log "moved existing $dst to $backup"
    fi
  fi
  if [ "${DRY_RUN:-0}" = "1" ]; then
    would "ln -sfn $src $dst"
    return 0
  fi
  mkdir -p "$(dirname "$dst")"
  ln -sfn "$src" "$dst"
}

# Detect macOS major version (e.g. "26" for Tahoe). Returns empty string off-mac.
macos_major() {
  if [ "$(uname)" = "Darwin" ]; then
    sw_vers -productVersion | cut -d. -f1
  fi
}

# sha256_of <file> — print the lowercase SHA-256 hex digest of a file.
# macOS has shasum; Linux has sha256sum.
sha256_of() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    return 1
  fi
}

# download_checked <url> <sha256> <dest> — download a file over HTTPS and
# require its SHA-256 to match. Returns 1 on network error or mismatch.
download_checked() {
  local url="$1" sha="$2" dest="$3"
  curl -fsSL --proto '=https' --tlsv1.2 --retry 3 -o "$dest" "$url" || return 1
  [ "$(sha256_of "$dest")" = "$sha" ]
}
