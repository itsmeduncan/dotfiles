#!/bin/bash
# install.sh — orchestrator for dotfiles bootstrap.
#
# Each phase is a module under lib/ that exposes a <name>_run function.
# Modules share helpers via lib/_common.sh (log/warn/ok/link/run/would).
#
# Flags:
#   --dry-run   Print every mutating action as "[DRY] would: ..." without executing.
#   --check     Audit mode: report drift (missing symlinks, mise/brew/macos state)
#               without making any changes.
#   --upgrade   Update mode: upgrade Brewfile packages and mise pins, refresh
#               .tool-versions and bootstrap-state.snapshot. In a terminal it
#               offers to remove packages no longer declared. May restart
#               services (for example postgresql). Cannot be combined with
#               --check.
#   --prune     With --upgrade: remove packages no longer declared without
#               prompting (`brew bundle cleanup --force`, `mise prune --yes`).
#   --skip=<phase>[,<phase>...]
#               Skip one or more phases. Phase names: preflight, brew, symlinks,
#               mise, agents, runtimes, android, macos, ssh.
#   --only=<phase>[,<phase>...]
#               Run only these phases. Cannot be combined with --skip.
#   --snapshot  Write bootstrap-state.snapshot recording current versions of
#               every brew/mise tool and plugin.
#   --help      Show this help.

set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "$0")" && pwd)"
export DOTFILES_DIR

# Phase ordering matters:
#   preflight → brew → symlinks (cheap, no deps) → mise (pinned release) →
#   agents → runtimes → android → macos → ssh
_PHASES=(preflight brew symlinks mise agents runtimes android macos ssh)

DRY_RUN=0
CHECK_MODE=0
UPGRADE=0
PRUNE=0
SKIP_PHASES=""
ONLY_PHASES=""
ONLY_SET=0
SKIP_SET=0
SNAPSHOT_ONLY=0

usage() {
  # Print the header comment block (line 2 to the first blank line), with "# " stripped.
  sed -n '2,/^$/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
}

# Trim spaces around each comma-separated entry and drop empty entries, so
# `--only=symlinks, mise` works like `--only=symlinks,mise`.
_normalize_phases() {
  local raw="$1" item out=""
  local IFS=','
  local items=()
  read -ra items <<<"$raw" || true
  # The `${arr[@]+...}` form is the bash 3.2-safe way to loop an empty array
  # under `set -u`.
  for item in ${items[@]+"${items[@]}"}; do
    item="${item#"${item%%[![:space:]]*}"}"
    item="${item%"${item##*[![:space:]]}"}"
    [ -n "$item" ] || continue
    out="${out:+$out,}$item"
  done
  printf '%s' "$out"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --check) CHECK_MODE=1 ;;
    --upgrade) UPGRADE=1 ;;
    --prune) PRUNE=1 ;;
    --skip=*)
      SKIP_PHASES="${SKIP_PHASES:+$SKIP_PHASES,}${1#--skip=}"
      SKIP_SET=1
      ;;
    --only=*)
      ONLY_PHASES="${ONLY_PHASES:+$ONLY_PHASES,}${1#--only=}"
      ONLY_SET=1
      ;;
    --snapshot) SNAPSHOT_ONLY=1 ;;
    --help | -h)
      usage
      exit 0
      ;;
    *)
      echo "Unknown flag: $1" >&2
      usage
      exit 64
      ;;
  esac
  shift
done

if [ "$ONLY_SET" = 1 ] && [ "$SKIP_SET" = 1 ]; then
  echo "Use --only or --skip, not both." >&2
  exit 64
fi
if [ "$UPGRADE" = 1 ] && [ "$CHECK_MODE" = 1 ]; then
  echo "--upgrade cannot be combined with --check." >&2
  exit 64
fi
if [ "$UPGRADE" = 1 ] && [ "$SNAPSHOT_ONLY" = 1 ]; then
  echo "--upgrade cannot be combined with --snapshot." >&2
  exit 64
fi
if [ "$PRUNE" = 1 ] && [ "$UPGRADE" != 1 ]; then
  echo "--prune requires --upgrade." >&2
  exit 64
fi

ONLY_PHASES="$(_normalize_phases "$ONLY_PHASES")"
SKIP_PHASES="$(_normalize_phases "$SKIP_PHASES")"
if [ "$ONLY_SET" = 1 ] && [ -z "$ONLY_PHASES" ]; then
  echo "--only needs at least one phase (phases: ${_PHASES[*]})." >&2
  exit 64
fi
if [ "$SKIP_SET" = 1 ] && [ -z "$SKIP_PHASES" ]; then
  echo "--skip needs at least one phase (phases: ${_PHASES[*]})." >&2
  exit 64
fi

export DRY_RUN CHECK_MODE UPGRADE PRUNE

# Reject a misspelled phase: `--only=bogus` used to skip every phase and
# still print "install.sh complete".
for _p in ${ONLY_PHASES//,/ } ${SKIP_PHASES//,/ }; do
  case " ${_PHASES[*]} " in
    *" $_p "*) ;;
    *)
      echo "Unknown phase: $_p (phases: ${_PHASES[*]})" >&2
      exit 64
      ;;
  esac
done

# shellcheck source=lib/_common.sh
. "$DOTFILES_DIR/lib/_common.sh"

# --snapshot is a standalone mode: write (or, with --check, verify) the
# bootstrap-state.snapshot file and exit. Does not run install phases.
if [ "$SNAPSHOT_ONLY" = "1" ]; then
  # shellcheck source=lib/snapshot.sh
  . "$DOTFILES_DIR/lib/snapshot.sh"
  if [ "$CHECK_MODE" = "1" ]; then
    SNAPSHOT_MODE="check"
  else
    SNAPSHOT_MODE="write"
  fi
  export SNAPSHOT_MODE
  snapshot_run
  exit $?
fi

_should_run() {
  local phase="$1"
  if [ -n "$ONLY_PHASES" ]; then
    case ",$ONLY_PHASES," in
      *",$phase,"*) return 0 ;;
      *) return 1 ;;
    esac
  fi
  case ",$SKIP_PHASES," in
    *",$phase,"*) return 1 ;;
  esac
  return 0
}

if [ "$DRY_RUN" = "1" ]; then
  log "DRY RUN — no changes will be made"
fi
if [ "$CHECK_MODE" = "1" ]; then
  log "CHECK MODE — auditing without changes"
fi
if [ "$UPGRADE" = "1" ]; then
  log "UPGRADE MODE — Brewfile packages and mise tools will be upgraded"
fi

for phase in "${_PHASES[@]}"; do
  if ! _should_run "$phase"; then
    log "skipping phase: $phase"
    continue
  fi
  # shellcheck source=/dev/null
  . "$DOTFILES_DIR/lib/${phase}.sh"
  log "▸ phase: $phase"
  "${phase}_run"
done

# An upgrade changes pins, locks and installed versions; refresh the snapshot
# in the same run so it does not go stale. --dry-run previews the write.
if [ "$UPGRADE" = "1" ]; then
  # shellcheck source=lib/snapshot.sh
  . "$DOTFILES_DIR/lib/snapshot.sh"
  SNAPSHOT_MODE="write"
  snapshot_run
fi

if [ "$WARN_COUNT" -gt 0 ]; then
  if [ "$CHECK_MODE" = "1" ]; then
    err "check found $WARN_COUNT problem(s); see the WARN lines above"
    exit 1
  fi
  if [ "${DOTFILES_CI:-0}" = "1" ]; then
    err "install finished with $WARN_COUNT warning(s); CI treats them as failures"
    exit 1
  fi
  warn "install.sh complete with $WARN_COUNT warning(s); see the WARN lines above"
  exit 0
fi
ok "install.sh complete"
