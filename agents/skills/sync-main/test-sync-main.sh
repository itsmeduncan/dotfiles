#!/usr/bin/env bash
# Regression tests for sync-main.sh. Builds a throwaway repo with a bare origin
# and every branch/worktree shape the script must keep or remove, runs the
# script, and checks the result. No network; nothing outside a temp directory.
#
# Usage: bash agents/skills/sync-main/test-sync-main.sh

# Each check passes its condition as a single-quoted string that `check`
# evaluates later, so variables there are read through eval on purpose.
# shellcheck disable=SC2016,SC2034

set -euo pipefail

script="$(cd "$(dirname "$0")" && pwd)/sync-main.sh"
root=$(mktemp -d "${TMPDIR:-/tmp}/sync-main-test.XXXXXX")
trap 'rm -rf "$root"' EXIT

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

failures=0
pass() { echo "ok   - $1"; }
fail() {
  echo "FAIL - $1"
  failures=$((failures + 1))
}
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

commit() { # commit <file> <content> <subject>
  printf '%s\n' "$2" >"$1"
  git add "$1"
  git commit -q --allow-empty-message -m "$3"
}

# --- fixture ---------------------------------------------------------------
cd "$root"
git init -q --bare -b main origin.git
git clone -q origin.git repo 2>/dev/null
cd repo
git checkout -q -b main
commit README.md "hello" "Update README.md"
git push -q -u origin main
git remote set-head origin main

# Must be REMOVED.
git branch merged main # ancestor of main

git checkout -q -b squashed main # squash-merged: content on main, patches differ
commit s1.txt one "squash part 1"
commit s2.txt two "squash part 2"
git checkout -q main
git merge -q --squash squashed && git commit -q -m "Squash: squashed"

git checkout -q -b picked main~1 # cherry-picked: same patch, new SHA
commit p.txt pick "pick me"
git checkout -q main
git cherry-pick picked >/dev/null

# Squash-merged, then main rewrote the file the branch touched. merge-tree
# resurrects the old copy, so content_landed misses it; squash_landed catches
# the branch's whole diff as a patch already on main.
git checkout -q -b squash-rewritten main
commit sr.txt original "sr change"
git checkout -q main
git merge -q --squash squash-rewritten && git commit -q -m "Squash: squash-rewritten"
git rm -q sr.txt && git commit -q -m "Later: drop sr.txt"

git worktree add -q -b wt-merged ../wt-merged main # clean worktree, merged

# The PR got one more commit after this local copy; the squash holds both, and
# the later commit rewrote the file, so no git-only check sees it. Its tip is an
# ancestor of the merged PR head, which this repo lacks until it fetches
# refs/pull/7/head.
git checkout -q -b pr-ahead main
commit pa.txt "first version of pa" "pr-ahead part 1"
git push -q origin pr-ahead
git clone -q ../origin.git ../pr7 2>/dev/null
(cd ../pr7 && git checkout -q pr-ahead && commit pa.txt "second version of pa" "pr-ahead part 2" \
  && git push -q origin HEAD:refs/pull/7/head)
pr7_head=$(git ls-remote origin refs/pull/7/head | cut -f1)
git checkout -q main
printf '%s\n' "second version of pa" >pa.txt && git add pa.txt && git commit -q -m "Squash: pr-ahead (#7)"

# A second commit re-landed through another PR: main holds its lines inside a
# bigger change, so its patch id differs, but every line it adds is on main.
git checkout -q -b relanded main
commit rl.txt "alpha line of rl" "relanded part 1"
printf '%s\n' "alpha line of rl" "bravo line of rl" >rl.txt && git add rl.txt && git commit -q -m "relanded part 2"
git checkout -q main
printf '%s\n' "alpha line of rl" "charlie line of rl" "bravo line of rl" >rl.txt
git add rl.txt && git commit -q -m "Reland: rl with more (#8)"

# Reworked before the squash: PR #11 carries an amended copy of the branch's
# commit (one line changed over a conflict), and main holds the squash. No
# patch id or line check matches; range-diff pairs the two commits.
rw_lines() { for i in 1 2 3 4 5 6 7 8 9 10; do echo "rework line $i of the file $1"; done; }
git checkout -q -b reworked main
rw_lines a >rw.txt && git add rw.txt && git commit -q -m "rework it"
git checkout -q --detach main
{ rw_lines a | sed 's/line 5 /line 5 amended /'; } >rw.txt
git add rw.txt && git commit -q -m "rework it"
pr11_head=$(git rev-parse HEAD)
git push -q origin HEAD:refs/pull/11/head
git checkout -q main
git checkout -q "$pr11_head" -- rw.txt && git commit -q -m "Rework it (#11)"

# Same shape, but with one more commit that never went into PR #12: kept.
git checkout -q -b reworked-extra main~1
rw_lines b >rwx.txt && git add rwx.txt && git commit -q -m "rework extra"
git checkout -q --detach main~1
{ rw_lines b | sed 's/line 4 /line 4 amended /'; } >rwx.txt
git add rwx.txt && git commit -q -m "rework extra"
pr12_head=$(git rev-parse HEAD)
git push -q origin HEAD:refs/pull/12/head
git checkout -q reworked-extra
commit rwx-more.txt "unshipped follow-up work" "rework extra, never in a PR"
git checkout -q main
git checkout -q "$pr12_head" -- rwx.txt && git commit -q -m "Rework extra (#12)"

# Tip is exactly the head of closed PR #13: GitHub keeps it, so it goes.
git checkout -q -b closed-pr main
commit cp.txt "abandoned idea" "closed pr work"
pr13_head=$(git rev-parse HEAD)
git checkout -q main

# "release" inside a feature name is not a release branch, even as its first word.
git branch feature/wr1-release-gate main
git branch fix/release-and-recovery main

# Must be KEPT.
git branch release/1.0 main~2
git branch hotfix/release-1 main~2
git branch hotfix/release-v2.1 main~2
git worktree add -q -b release/2.0 ../wt-release main # clean and merged, still a release line

# Work after the head of closed PR #14.
git checkout -q -b closed-pr-extra main
commit cpe.txt "closed pr content" "closed pr 14 work"
pr14_head=$(git rev-parse HEAD)
commit cpe.txt "local work after closing" "more local work"
git checkout -q main
git checkout -q -b same-subject main # same subject as main, different content
commit other.txt different "Update README.md"

git checkout -q -b no-message main
commit nomsg.txt unique ""

git checkout -q -b gone main # squash-landed, remote deleted, then new work
commit g1.txt first "gone part 1"
git push -q -u origin gone
git checkout -q main
git merge -q --squash gone && git commit -q -m "Squash: gone"
git push -q origin --delete gone
git checkout -q gone
commit g2.txt unpushed "gone part 2, never pushed"
git checkout -q main

# Same name as merged PR #9, but with a commit after the PR head.
git checkout -q -b pr-extra main
commit pe.txt "pr nine content" "pr-extra part 1"
pr9_head=$(git rev-parse HEAD)
commit pe.txt "local work after the PR" "pr-extra part 2"
git checkout -q main
printf '%s\n' "pr nine content" >pe.txt && git add pe.txt && git commit -q -m "Squash: pr-extra (#9)"

# Most lines re-landed, one did not: unmerged work.
git checkout -q -b relanded-partial main
commit rp.txt "delta line of rp" "partial part 1"
printf '%s\n' "delta line of rp" "unshipped line of rp" >rp.txt && git add rp.txt && git commit -q -m "partial part 2"
git checkout -q main
printf '%s\n' "delta line of rp" "echo line of rp" >rp.txt && git add rp.txt && git commit -q -m "Reland: rp (#10)"

{
  printf '7\t%s\tpr-ahead\tMERGED\n' "$pr7_head"
  printf '9\t%s\tpr-extra\tMERGED\n' "$pr9_head"
  printf '11\t%s\tagent/rework\tMERGED\n' "$pr11_head"
  printf '12\t%s\tagent/rework-extra\tMERGED\n' "$pr12_head"
  printf '13\t%s\tclosed-pr\tCLOSED\n' "$pr13_head"
  printf '14\t%s\tclosed-pr-extra\tCLOSED\n' "$pr14_head"
} >"$root/prs.tsv"
export SYNC_MAIN_PRS="$root/prs.tsv"

git worktree add -q -b wt-untracked ../wt-untracked main
echo precious >../wt-untracked/new.py

git worktree add -q -b wt-modified ../wt-modified main
echo edit >>../wt-modified/README.md

git worktree add -q -b wt-locked ../wt-locked main
git worktree lock --reason "agent running" ../wt-locked

git worktree add -q --detach ../wt-detached main

git push -q origin main

# origin moves ahead, so the script must fast-forward main.
git clone -q ../origin.git ../other 2>/dev/null
(cd ../other && commit upstream.txt up "Upstream change" && git push -q origin main)

# The main checkout sits on a finished branch with an unrelated uncommitted
# edit and an untracked file, which must survive the switch to main.
git checkout -q merged
echo "local edit" >>README.md
echo "scratch" >untracked-note.txt

# --- dry run changes nothing --------------------------------------------------
before=$(
  git for-each-ref --format='%(refname) %(objectname)' refs/heads
  git worktree list --porcelain
  git status --porcelain
)
bash "$script" --dry-run >"$root/dry.out"
after=$(
  git for-each-ref --format='%(refname) %(objectname)' refs/heads
  git worktree list --porcelain
  git status --porcelain
)
check "dry run changes nothing" '[ "$before" = "$after" ]'

# --- real run -----------------------------------------------------------------
bash "$script" >"$root/run.out" 2>&1 || fail "script exited non-zero"

has_branch() { git show-ref --verify --quiet "refs/heads/$1"; }
for b in merged squashed picked squash-rewritten wt-merged pr-ahead relanded reworked closed-pr feature/wr1-release-gate fix/release-and-recovery; do
  check "removes finished branch $b" '! has_branch "$b"'
done
check "removes clean merged worktree" '[ ! -d ../wt-merged ]'
for b in release/1.0 hotfix/release-1 hotfix/release-v2.1 release/2.0 same-subject no-message gone pr-extra relanded-partial reworked-extra closed-pr-extra wt-untracked wt-modified wt-locked; do
  check "keeps branch $b" 'has_branch "$b"'
done
check "keeps untracked work" '[ -f ../wt-untracked/new.py ]'
check "keeps modified worktree" 'grep -q edit ../wt-modified/README.md'
check "keeps locked worktree" '[ -d ../wt-locked ]'
check "keeps release worktree" '[ -d ../wt-release ]'
check "keeps detached worktree" '[ -d ../wt-detached ]'
check "main checkout is on main" '[ "$(git branch --show-current)" = main ]'
check "main fast-forwarded to origin" '[ "$(git rev-parse main)" = "$(git rev-parse origin/main)" ] && [ -f upstream.txt ]'
check "uncommitted edit kept in place" 'grep -q "local edit" README.md'
check "untracked file kept in place" '[ -f untracked-note.txt ]'
check "no stash created" '[ -z "$(git stash list)" ]'
check "report lists 11 removals" 'grep -q "^Removed (11):" "$root/run.out"'
check "report names the kept release branch" 'grep -q "release/1.0: a release branch" "$root/run.out"'
check "report names the kept release worktree" 'grep -q "wt-release (release/2.0): a release branch" "$root/run.out"'

# --- second run is a no-op ----------------------------------------------------
bash "$script" >"$root/run2.out" 2>&1
check "second run removes nothing" 'grep -q "^Removed (0):" "$root/run2.out"'

if ((failures)); then
  echo "--- first run output:"
  cat "$root/run.out"
  echo "$failures check(s) failed"
  exit 1
fi
echo "all checks passed"
