#!/usr/bin/env bash
# sync-main: move the main checkout to the default branch, fast-forward it, and
# remove finished worktrees and branches. Never prompts: the rules below decide,
# and whatever they keep is listed in the report with the reason.
#
# Safety rules (each one is a case in test-sync-main.sh):
# - Never stash, and never discard uncommitted or untracked work.
# - A branch is finished only when its CONTENT is already on main: an ancestor,
#   every patch already on main (`git cherry`), merging it would leave main's
#   tree unchanged, its whole diff is one patch already on main (catches a
#   squash merge even after main rewrote the touched files), every unique
#   commit's added lines are already in the same files on main (a commit that
#   re-landed through another PR), its tip is the head of a merged GitHub PR
#   or an ancestor of one, every unique commit is paired by `git range-diff`
#   with a commit of a PR merged since the branch forked (reworked before the
#   squash) or has its lines on main, or its tip is exactly the head of a
#   closed PR, which GitHub keeps (`gh`, when available). Commit subjects and
#   a `[gone]` upstream are NOT evidence: both deleted unmerged work.
# - Never touch main, master or a release branch (release_branch).
# - Keep a worktree that is locked, detached, has tracked OR untracked changes,
#   or is the working directory of a running process.
# - Report "Removed" only for a command that succeeded.
#
# Usage: sync-main.sh [--dry-run]   (run from anywhere inside the repo)
#
# Bash 3.2 compatible (macOS /bin/bash): no associative arrays, no mapfile.
# Needs git >= 2.38 (`git merge-tree --write-tree`).

set -uo pipefail

dry_run=0
[ "${1:-}" = "--dry-run" ] && dry_run=1

removed=()
kept=()
notes=()

die() {
  echo "sync-main: $1" >&2
  exit 1
}

# Run a mutating git command, or print it under --dry-run. On failure, keep the
# first line of git's message in $act_err and return non-zero.
act_err=""
act() {
  if ((dry_run)); then
    echo "[dry-run] $*"
    return 0
  fi
  act_err=$("$@" 2>&1 >/dev/null) && return 0
  act_err=$(printf '%s' "$act_err" | head -1)
  return 1
}

main_checkout() {
  local common
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) \
    || die "not inside a git repository; cd into one and run again"
  dirname "$common"
}

default_branch() {
  local ref
  if ref=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null); then
    echo "${ref#origin/}"
  elif git show-ref --verify --quiet refs/heads/main; then
    echo main
  elif git show-ref --verify --quiet refs/heads/master; then
    echo master
  else
    die "no origin/HEAD, main or master branch; set one with: git remote set-head origin --auto"
  fi
}

# Current working directory of every running process, one per line.
process_cwds() {
  lsof -a -d cwd -Fn 2>/dev/null | sed -n 's/^n//p'
}

# True when a running process (a builder, precheck, another agent) uses $1.
in_use() {
  local wt=$1 cwd
  while IFS= read -r cwd; do
    case "$cwd" in "$wt" | "$wt"/*) return 0 ;; esac
  done <<<"$cwds"
  return 1
}

# Merging $1 into $main would produce exactly $main's tree: everything on the
# branch is already on main, even when it landed as a squash merge. This misses
# a squash whose files $main later rewrote, because the 3-way merge resurrects
# the branch's old copies; squash_landed covers that.
content_landed() {
  local merged
  merged=$(git merge-tree --write-tree "$main" "$1" 2>/dev/null) || return 1
  [ "$(printf '%s\n' "$merged" | head -1)" = "$(git rev-parse "$main^{tree}")" ]
}

# The branch's whole diff against its merge-base, as one synthetic commit. When
# $main already holds that exact patch, the branch landed as a squash merge,
# even after $main moved on and rewrote the files the branch touched. A branch
# that carries extra unmerged work has a different combined patch, so this
# keeps it. Patch-id based, so it needs no network.
squash_landed() {
  local base synth res
  base=$(git merge-base "$main" "$1" 2>/dev/null) || return 1
  synth=$(git commit-tree "$1^{tree}" -p "$base" -m _ 2>/dev/null) || return 1
  res=$(git cherry "$main" "$synth" 2>/dev/null) || return 1
  [ "${res%% *}" = "-" ]
}

# Every line of 8 or more characters that commit $1 adds is already in the
# same file on $main. This catches a commit that re-landed through another PR
# (rebased or squashed with others, so its patch id changed) when nothing on
# main has since rewritten those lines. A commit that adds no such line (only
# deletions, a merge, a tiny edit) proves nothing and fails.
commit_lines_on_main() {
  local c=$1 f tmp checked=0
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/sync-main.XXXXXX") || return 1
  while IFS= read -r f; do
    git show --format= --unified=0 --no-renames "$c" -- "$f" 2>/dev/null \
      | awk '/^\+/ && !/^\+\+\+ / { s = substr($0, 2); gsub(/^[ \t]+|[ \t]+$/, "", s); if (length(s) >= 8) print s }' \
        >"$tmp/added"
    [ -s "$tmp/added" ] || continue
    git show "$main:$f" 2>/dev/null \
      | awk '{ gsub(/^[ \t]+|[ \t]+$/, ""); print }' >"$tmp/main" \
      || {
        checked=-1
        break
      }
    [ -s "$tmp/main" ] || {
      checked=-1
      break
    }
    # Write the difference to a file rather than piping into `grep -q`: the
    # reader exits early, the writer takes SIGPIPE, and `pipefail` would then
    # report "no new lines" for a commit that has them — the direction that
    # deletes a branch whose work is not on main.
    grep -vxFf "$tmp/main" "$tmp/added" >"$tmp/new" || true
    if [ -s "$tmp/new" ]; then
      checked=-1
      break
    fi
    checked=$((checked + 1))
  done < <(git diff-tree --no-commit-id --name-only -r --no-renames "$c" 2>/dev/null)
  rm -rf "$tmp"
  [ "$checked" -gt 0 ]
}

# Every commit on the branch that is not already a patch on main passes
# commit_lines_on_main.
lines_landed() {
  local cherry line any=0
  cherry=$(git cherry "$main" "$1" 2>/dev/null) || return 1
  while IFS= read -r line; do
    case "$line" in
      "+ "*)
        commit_lines_on_main "${line#+ }" || return 1
        any=1
        ;;
    esac
  done <<<"$cherry"
  ((any))
}

# Make sure PR $1's head commit $2 is here: fetch refs/pull/N/head when it is
# missing, which changes no branch.
have_pr_head() {
  git cat-file -e "$2^{commit}" 2>/dev/null \
    || git fetch -q origin "refs/pull/$1/head" >/dev/null 2>&1
}

# The branch tip is the head of a merged GitHub PR, or an ancestor of the head
# of a merged PR from a branch of the same name (the PR got more commits after
# this local copy). The one signal that survives a squash which shifted every
# patch id. $prs is loaded once at startup and stays empty without gh, so this
# returns false and the git-only checks above decide.
merged_pr() {
  [ -n "$prs" ] || return 1
  local br=$1 tip num oid name state
  tip=$(git rev-parse --verify --quiet "$br" 2>/dev/null) || return 1
  while IFS=$'\t' read -r num oid name state; do
    [ "$state" = MERGED ] || continue
    [ "$oid" = "$tip" ] && return 0
    [ "$name" = "$br" ] || continue
    have_pr_head "$num" "$oid" || continue
    git merge-base --is-ancestor "$tip" "$oid" 2>/dev/null && return 0
  done <<<"$prs"
  return 1
}

# The branch tip is exactly the head of a CLOSED (unmerged) PR. Someone closed
# that PR on purpose, and GitHub keeps refs/pull/N/head, so deleting the local
# copy loses nothing. A commit after the PR head makes the tip differ: kept.
closed_pr() {
  [ -n "$prs" ] || return 1
  local tip num oid name state
  tip=$(git rev-parse --verify --quiet "$1" 2>/dev/null) || return 1
  while IFS=$'\t' read -r num oid name state; do
    [ "$state" = CLOSED ] && [ "$oid" = "$tip" ] && return 0
  done <<<"$prs"
  return 1
}

# Branch commits that `git range-diff` pairs with a commit of merged PR $1
# (head $2), one full sha per line. range-diff pairs a commit with its
# reworked copy (rebased over conflicts, amended in review) by diff
# similarity, not by subject.
paired_in_pr() {
  local br=$1 num=$2 oid=$3 bbase pbase sha
  have_pr_head "$num" "$oid" || return 0
  bbase=$(git merge-base "$main" "$br" 2>/dev/null) || return 0
  pbase=$(git merge-base "$main" "$oid" 2>/dev/null) || return 0
  git range-diff --no-color "$bbase..$br" "$pbase..$oid" 2>/dev/null \
    | sed -nE 's/^ *[0-9]+: +([0-9a-f]+) [=!] .*/\1/p' \
    | while IFS= read -r sha; do git rev-parse --verify --quiet "$sha^{commit}"; done
}

# Merged PRs that landed on main after the branch forked: the "(#N)" a squash
# commit ends with, or the "#N" of a "Merge pull request" commit, kept only when $prs lists N as merged. Prints
# "number<TAB>head sha".
prs_since() {
  local base n
  base=$(git merge-base "$main" "$1" 2>/dev/null) || return 0
  git log --format=%s "$base..$main" | sed -nE -e 's/.*\(#([0-9]+)\)$/\1/p' -e 's/^Merge pull request #([0-9]+) .*/\1/p' | sort -un \
    | while IFS= read -r n; do
      awk -F'\t' -v n="$n" '$1 == n && $4 == "MERGED" { print $1 "\t" $2 }' <<<"$prs"
    done
}

# Every unique commit landed through a merged PR: either range-diff pairs it
# with a commit of a PR merged since the branch forked (a commit reworked
# before the squash), or its added lines are on main (commit_lines_on_main).
# The PR's squash commit, not the subject match, is the evidence: the pairing
# compares the commits' diffs.
reworked_in_pr() {
  [ -n "$prs" ] || return 1
  local br=$1 cherry paired="" num oid line
  cherry=$(git cherry "$main" "$br" 2>/dev/null) || return 1
  while IFS=$'\t' read -r num oid; do
    [ -n "$num" ] && paired+=$(paired_in_pr "$br" "$num" "$oid")$'\n'
  done < <(prs_since "$br")
  [ -n "${paired//$'\n'/}" ] || return 1
  while IFS= read -r line; do
    case "$line" in
      "+ "*)
        grep -qxF "${line#+ }" <<<"$paired" && continue
        commit_lines_on_main "${line#+ }" || return 1
        ;;
    esac
  done <<<"$cherry"
  return 0
}

# Every PR as "number<TAB>head sha<TAB>head branch<TAB>state" (MERGED, CLOSED
# or OPEN), one per line. One `gh` call for the whole run; empty when gh is
# missing, unauthenticated, offline or the remote is not GitHub.
# SYNC_MAIN_PRS names a file in the same format instead, for the tests.
prs=""
load_prs() {
  if [ -n "${SYNC_MAIN_PRS:-}" ]; then
    prs=$(cat "$SYNC_MAIN_PRS")
    return 0
  fi
  command -v gh >/dev/null 2>&1 || return 0
  prs=$(gh pr list --state all --limit 1000 \
    --json number,headRefOid,headRefName,state \
    --jq '.[] | "\(.number)\t\(.headRefOid)\t\(.headRefName)\t\(.state)"' 2>/dev/null) || prs=""
}

# The skill's "finished" test: any one of these means the work landed.
finished() {
  local br=$1 cherry
  git merge-base --is-ancestor "$br" "$main" && return 0
  # A failed `git cherry` must not read as "no unique commits".
  if cherry=$(git cherry "$main" "$br" 2>/dev/null); then
    grep -q '^+' <<<"$cherry" || return 0
  fi
  content_landed "$br" && return 0
  squash_landed "$br" && return 0
  lines_landed "$br" && return 0
  merged_pr "$br" && return 0
  reworked_in_pr "$br" && return 0
  closed_pr "$br"
}

unique_subjects() {
  git log --format='    %s' "$main..$1" | head -5
}

update_main() {
  local current
  current=$(git branch --show-current)
  if [ "$current" != "$main" ] && ! act git checkout "$main"; then
    # git carries uncommitted changes across a checkout when they do not
    # conflict; when they do, it refuses and touches nothing.
    notes+=("stayed on ${current:-a detached HEAD}: checkout of $main failed ($act_err)")
  fi
  act git fetch --prune origin || notes+=("git fetch failed ($act_err); cleanup used the local $main")
  if { [ "$(git branch --show-current)" = "$main" ] || ((dry_run)); } \
    && git rev-parse --verify --quiet "origin/$main" >/dev/null \
    && ! act git merge --ff-only "origin/$main"; then
    # Fast-forward only: unrelated uncommitted files stay in place, and
    # overlapping ones make git refuse without changing anything.
    notes+=("$main not fast-forwarded ($act_err)")
  fi
  act git worktree prune || true
}

# Parse `git worktree list --porcelain` and judge every linked worktree.
clean_worktrees() {
  local wt="" br="" locked=0 line
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) wt=${line#worktree } br="" locked=0 ;;
      "branch refs/heads/"*) br=${line#branch refs/heads/} ;;
      "detached") br="(detached)" ;;
      "locked" | "locked "*) locked=1 ;;
      "")
        [ -n "$wt" ] && [ "$wt" != "$top" ] && clean_worktree "$wt" "$br" "$locked"
        wt=""
        ;;
    esac
  done < <(git worktree list --porcelain && echo)
}

clean_worktree() {
  local wt=$1 br=$2 locked=$3
  if ((locked)); then
    kept+=("worktree $wt (${br:-?}): locked")
  elif [ "$br" = "(detached)" ] || [ -z "$br" ]; then
    kept+=("worktree $wt: detached HEAD")
  elif release_branch "$br"; then
    kept+=("worktree $wt ($br): a release branch, never touched")
  elif in_use "$wt"; then
    kept+=("worktree $wt ($br): a running process uses it")
  elif [ -n "$(git -C "$wt" status --porcelain 2>/dev/null)" ]; then
    kept+=("worktree $wt ($br): uncommitted or untracked changes")
  elif ! finished "$br"; then
    kept+=("worktree $wt ($br): unique commits"$'\n'"$(unique_subjects "$br")")
  elif ! act git worktree remove "$wt"; then
    # No --force: git refuses a worktree it considers unclean.
    kept+=("worktree $wt ($br): git refused to remove it ($act_err)")
  elif ! act git branch -D "$br"; then
    removed+=("worktree $wt")
    kept+=("branch $br: delete failed ($act_err)")
  else
    removed+=("worktree $wt and branch $br")
  fi
}

# A release line: "release" as a whole name segment (release, release/1.0,
# release-2026.1, releases/x). Under a prefix, "release-" needs a version after
# it (hotfix/release-1, hotfix/release-v2.1): fix/release-and-recovery is work
# about releases, and so is feature/wr344-release-gate-state.
release_branch() {
  case "$1" in
    release-*) return 0 ;;
  esac
  case "/$1" in
    */release | */release/* | */releases/* | */release-[0-9]* | */release-v[0-9]*) return 0 ;;
  esac
  return 1
}

clean_branches() {
  local br wtpath
  while IFS=$'\t' read -r br wtpath; do
    # Skip a branch checked out in a linked worktree (judged above) or still
    # checked out in the main checkout (its checkout of $main failed). A dry
    # run only pretends to switch, so it judges the main checkout's branch.
    [ -n "$wtpath" ] && { [ "$wtpath" != "$top" ] || ((! dry_run)); } && continue
    case "$br" in main | master | "$main") continue ;; esac
    if release_branch "$br"; then
      kept+=("branch $br: a release branch, never touched")
      continue
    fi
    if ! finished "$br"; then
      kept+=("branch $br: unique commits"$'\n'"$(unique_subjects "$br")")
    elif act git branch -D "$br"; then
      removed+=("branch $br")
    else
      kept+=("branch $br: delete failed ($act_err)")
    fi
  done < <(git for-each-ref --format='%(refname:short)%09%(worktreepath)' refs/heads)
}

report() {
  local item
  ((dry_run)) && echo "(dry run: nothing was changed)"
  echo "Removed (${#removed[@]}):"
  for item in "${removed[@]+"${removed[@]}"}"; do echo "  - $item"; done
  echo "Kept (${#kept[@]}):"
  for item in "${kept[@]+"${kept[@]}"}"; do echo "  - $item"; done
  for item in "${notes[@]+"${notes[@]}"}"; do echo "Note: $item"; done
  echo "Now on: $(git branch --show-current) @ $(git log -1 --format='%h %s')"
}

top=$(main_checkout)
cd "$top" || die "cannot cd to the main checkout $top"
main=$(default_branch)
cwds=$(process_cwds)
load_prs

update_main
clean_worktrees
clean_branches
report
