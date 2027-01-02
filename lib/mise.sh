#!/bin/bash
# mise: symlink the pinned tool manifest and install everything declared in it.
# shellcheck source=lib/_common.sh
. "$DOTFILES_DIR/lib/_common.sh"

# mise comes from its official release, pinned and checksummed, not Homebrew.
# Homebrew builds mise with macOS's TLS stack, which stops at TLS 1.2; the
# sigstore trust-root server needs TLS 1.3, so every attestation check failed
# and no attested tool installed. The release build uses rustls.
MISE_VERSION="2026.11.14"
MISE_SHA256_MACOS_ARM64="76ff289e5ef2ffdeec54ad75275795d3e05699cb74b9f2f656652d3d1ddd7d11"
MISE_SHA256_MACOS_X64="4ad598c502813f63cb9a82518f60e66f25d2c715e5bd5b949ca66323e94bd154"
MISE_SHA256_LINUX_ARM64="6afd537b39e2b1fe6594d4448318293d7e8c85469cbb51a6a01b28a6f26fbaf5"
MISE_SHA256_LINUX_X64="42a3ff51c24b4315d679a07bbc598e299dda12fea0dfc0d6f90a543495834831"
MISE_BIN="$HOME/.local/bin/mise"

mise_run() {
  link "$DOTFILES_DIR/mise.toml" "$HOME/.config/mise/config.toml"

  # A missing or wrong mise binary must not skip the pre-commit hook check
  # below. _mise_binary already reports the drift.
  if _mise_binary; then
    export PATH="$HOME/.local/bin:$PATH"

    if [ "${CHECK_MODE:-0}" = "1" ]; then
      if mise current &>/dev/null && ! mise current 2>&1 | grep -qiE 'missing|not installed'; then
        ok "mise tools satisfied"
      else
        warn "mise tools drift — run 'mise install'"
      fi
    else
      log "Activating mise + installing pinned tools..."
      # shellcheck disable=SC1091
      eval "$(mise activate bash)"

      if [ "${DRY_RUN:-0}" = "1" ]; then
        if [ "${UPGRADE:-0}" = "1" ]; then
          would "mise upgrade --bump --prune (bumps mise.toml pins)"
        fi
        would "mise install"
        if [ "${UPGRADE:-0}" = "1" ]; then
          if [ "${PRUNE:-0}" = "1" ]; then
            would "mise prune --yes (removes versions no config uses)"
          else
            would "mise prune (terminal only; otherwise skipped)"
          fi
          would "bin/sync-tool-versions"
        fi
      else
        if [ "${UPGRADE:-0}" = "1" ]; then
          log "Upgrading mise tools and bumping mise.toml pins..."
          if mise upgrade --bump --prune; then
            ok "mise tools upgraded"
          else
            warn "mise upgrade failed for one or more tools; run 'mise upgrade --bump' to retry"
          fi
        fi
        if ! _mise_install; then
          warn "mise install failed 3 times; run 'mise install' to see the failed tools"
        fi
        if [ "${UPGRADE:-0}" = "1" ]; then
          if [ "${PRUNE:-0}" = "1" ]; then
            if mise prune --yes; then
              ok "unused mise versions pruned"
            else
              warn "mise prune failed; run 'mise prune' to see the unused versions"
            fi
          elif [ -t 0 ]; then
            if mise prune; then
              ok "unused mise versions pruned"
            else
              log "mise prune skipped or declined"
            fi
          else
            log "mise prune skipped: no terminal. Rerun in a terminal, or use --prune to remove unused versions without prompting."
          fi
          if "$DOTFILES_DIR/bin/sync-tool-versions"; then
            ok ".tool-versions refreshed from mise.toml"
          else
            warn "bin/sync-tool-versions failed; run it by hand"
          fi
          log "mise.toml and .tool-versions changed; review and commit them"
        fi
        # `mise activate` updates PATH from a prompt hook, which never runs in a
        # script: refresh it now so later phases find the tools just installed
        # (nvim for the plugin sync, pre-commit below).
        eval "$(mise hook-env -s bash)"
      fi
    fi
  fi

  _precommit_hook
}

# Install the pinned mise release into ~/.local/bin, or report drift in check
# mode. Returns non-zero when no usable mise is there afterwards.
_mise_binary() {
  local have=""
  [ -x "$MISE_BIN" ] && have=$("$MISE_BIN" --version 2>/dev/null | awk '{print $1}')
  if [ "$have" = "$MISE_VERSION" ]; then
    [ "${CHECK_MODE:-0}" = "1" ] && ok "mise $MISE_VERSION (release build)"
    return 0
  fi
  if [ "${CHECK_MODE:-0}" = "1" ]; then
    warn "mise ${have:-missing} at $MISE_BIN; want $MISE_VERSION — run ./install.sh --only=mise"
    return 1
  fi
  if [ "${DRY_RUN:-0}" = "1" ]; then
    would "install mise $MISE_VERSION (release build) to $MISE_BIN"
    return 1
  fi
  local os arch sha
  case "$(uname -s)" in
    Darwin) os=macos ;;
    Linux) os=linux ;;
    *)
      warn "no pinned mise build for $(uname -s); install mise $MISE_VERSION by hand"
      return 1
      ;;
  esac
  case "$(uname -m)" in
    arm64 | aarch64)
      arch=arm64
      if [ "$os" = macos ]; then sha=$MISE_SHA256_MACOS_ARM64; else sha=$MISE_SHA256_LINUX_ARM64; fi
      ;;
    x86_64 | amd64)
      arch=x64
      if [ "$os" = macos ]; then sha=$MISE_SHA256_MACOS_X64; else sha=$MISE_SHA256_LINUX_X64; fi
      ;;
    *)
      warn "no pinned mise build for $(uname -m); install mise $MISE_VERSION by hand"
      return 1
      ;;
  esac
  local tarball="mise-v$MISE_VERSION-$os-$arch.tar.gz" tmp
  tmp=$(mktemp -d)
  log "Installing mise $MISE_VERSION (release build)..."
  if ! curl -fsSL --retry 3 -o "$tmp/$tarball" \
    "https://github.com/jdx/mise/releases/download/v$MISE_VERSION/$tarball"; then
    warn "mise $MISE_VERSION download failed; check the network and run ./install.sh --only=mise"
    rm -rf "$tmp"
    return 1
  fi
  if [ "$(sha256_of "$tmp/$tarball")" != "$sha" ]; then
    warn "mise $MISE_VERSION checksum mismatch; refusing to install it"
    rm -rf "$tmp"
    return 1
  fi
  tar -xzf "$tmp/$tarball" -C "$tmp" \
    && mkdir -p "$(dirname "$MISE_BIN")" \
    && install -m 0755 "$tmp/mise/bin/mise" "$MISE_BIN"
  local rc=$?
  rm -rf "$tmp"
  if [ "$rc" -ne 0 ]; then
    warn "mise $MISE_VERSION did not unpack into $MISE_BIN"
    return 1
  fi
  ok "mise $MISE_VERSION installed to $MISE_BIN"
  if [ -x "${HOMEBREW_PREFIX:-/opt/homebrew}/bin/mise" ]; then
    log "Homebrew's mise is still installed and fails attestation checks; remove it with: brew uninstall mise"
  fi
}

# mise does not retry a download that fails its checksum or does not unpack,
# and GitHub release downloads sometimes arrive damaged (CI saw a different
# tool fail on each run). Each attempt re-downloads only the tools still
# missing: mise clears a tool's download dir before it installs it.
_mise_install() {
  local attempt
  for attempt in 1 2 3; do
    mise install && return 0
    [ "$attempt" -lt 3 ] || break
    log "mise install failed (attempt $attempt of 3); retrying in $((attempt * 10))s"
    sleep $((attempt * 10))
  done
  return 1
}

# The repo's gitleaks/shellcheck/shfmt gate only runs if the git hook is
# installed in this clone.
_precommit_hook() {
  [ -d "$DOTFILES_DIR/.git" ] || [ -f "$DOTFILES_DIR/.git" ] || return 0
  local hook
  hook="$(git -C "$DOTFILES_DIR" rev-parse --git-path hooks/pre-commit)"
  case "$hook" in /*) ;; *) hook="$DOTFILES_DIR/$hook" ;; esac
  if [ -f "$hook" ] && grep -q pre-commit "$hook"; then
    if [ "${CHECK_MODE:-0}" = "1" ]; then ok "pre-commit hook installed"; fi
    return 0
  fi
  if [ "${CHECK_MODE:-0}" = "1" ]; then
    warn "pre-commit hook not installed (run: pre-commit install)"
    return 0
  fi
  if ! command -v pre-commit &>/dev/null; then
    warn "pre-commit not on PATH; run 'pre-commit install' in $DOTFILES_DIR later"
    return 0
  fi
  # Only the git hook: no --install-hooks. Building every hook environment
  # (node, go, python) needs the network and failed in CI; pre-commit builds
  # them on the first commit instead.
  if [ "${DRY_RUN:-0}" = "1" ]; then
    would "pre-commit install"
    return 0
  fi
  local out
  if ! out="$(cd "$DOTFILES_DIR" && pre-commit install -f 2>&1)"; then
    warn "pre-commit install failed: $out"
  fi
}
