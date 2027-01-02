#!/bin/sh
# PreToolUse hook (matcher: Bash): refuse the commands that CLAUDE.md forbids
# and that transcripts show agents running anyway. Prose rules were broken
# 55 times (pkill/killall by name) and 20 times (--no-verify) in one month, and
# the settings deny list for secret stores was bypassed by `cat`/`rg`.
#
# Exit 2 blocks the call; Claude Code shows stderr to the model, so every
# message says what to do instead. Anything else exits 0.
#
# POSIX sh: Claude Code may run hooks through dash.

set -u

# Read exactly one JSON value from stdin, never to end-of-file: Claude Code
# sometimes keeps a hook's stdin open, and a hook that waits for EOF hangs
# until its timeout and then fails open.
cmd=$(jq -n -r 'input | .tool_input.command // empty' 2>/dev/null) || exit 0
[ -n "$cmd" ] || exit 0

block() {
  printf 'bash-guard: %s\n' "$1" >&2
  exit 2
}

matches() { printf '%s\n' "$cmd" | grep -qE -- "$1"; }

# A command word at the start of a line or after ; & | ( or a sudo/exec prefix.
start='(^|[;&|(]|&&|\|\|)[[:space:]]*((sudo|exec|command|nohup)[[:space:]]+)?'

if matches "${start}(pkill|killall)([[:space:]]|$)"; then
  block "kill by name can stop processes dg runs. Find the PID of a process you started (\$!, pgrep -f with an exact pattern, lsof -i :PORT) and kill that PID."
fi

if matches "git[[:space:]].*--no-verify" || matches "git[[:space:]].*-c[[:space:]]*core\.hooksPath="; then
  block "skipping git hooks bypasses the repo's precheck. Fix what the hook reports, or ask dg with AskUserQuestion."
fi

# Force push (any form) that names main or master.
if matches "git[[:space:]].*push" \
  && matches "(--force|--force-with-lease|[[:space:]]-f([[:space:]]|$)|[[:space:]]\+[^[:space:]]+)" \
  && matches "([[:space:]:/+]|^)(main|master)([[:space:]]|$)"; then
  block "force push to main/master rewrites shared history. Push a branch and open a change or PR instead."
fi

# Secret stores. claude/settings.json denies Read() for these paths, but a Bash
# call never goes through Read(): `cat`, `head`, `rg` or `find` walked straight
# past the deny list. Only path operands match (start, whitespace, `/` or `=`
# before them), so prose that mentions ssh or .env stays allowed.
_secret_patterns='
(^|[[:space:]/=])\.ssh([/[:space:]]|$)
(^|[[:space:]/=])\.bootstrap/env\.sh
(^|[[:space:]/=])\.pi/agent/(auth|mcp)\.json
(^|[[:space:]/=])\.omp/agent/(agent\.db|mcp\.json|secrets\.yml|models\.local\.json)([[:space:]]|$)
(^|[[:space:]/=])\.omp/profiles/[^/[:space:]]+/agent/(agent\.db|mcp\.json|secrets\.yml|models\.local\.json)([[:space:]]|$)
(^|[[:space:]/=])\.local/share/opencode/auth\.json([[:space:]]|$)
(^|[[:space:]/=])\.claude/\.credentials\.json([[:space:]]|$)
(^|[[:space:]/=])\.codex/auth\.json([[:space:]]|$)
(^|[[:space:]/=])\.config/gcloud(/|[[:space:]]|$)
(^|[[:space:]/=])\.config/dotfiles-local(/|[[:space:]]|$)
(^|[[:space:]/=])\.kube/config([[:space:]]|$)
(^|[[:space:]/=])\.config/gh/hosts\.yml
(^|[[:space:]/=])\.docker/config\.json
(^|[[:space:]/=])\.aws(/|[[:space:]]|$)
(^|[[:space:]/=])\.netrc([[:space:]]|$)
(^|[[:space:]/=])\.claude\.json([[:space:]]|$)
'
# shellcheck disable=SC2086 # word-split on purpose: one ERE per line
for _p in $_secret_patterns; do
  if matches "$_p"; then
    block "that reads a secret store (ssh keys, shell env, agent auth, cloud credentials), which the settings deny list forbids. Ask dg for the one value a task really needs."
  fi
done

# .env files: block .env and env-specific files, but allow documentation
# templates (.env.example, .env.sample, .env.template) when no real env file is
# named. Read(**/.env.*) in settings covers the Read tool separately.
_env_re='(^|[[:space:]/=])\.env(\.[[:alnum:]_.-]+)?([[:space:]]|$)'
if matches "$_env_re"; then
  _rest=$(printf '%s\n' "$cmd" | sed -E 's/(^|[[:space:]/=])\.env\.(example|sample|template)([[:space:]]|$)/ /g')
  if printf '%s\n' "$_rest" | grep -qE -- "$_env_re"; then
    block "that reads an .env file, which may hold secrets. Ask dg for the one value a task really needs."
  fi
fi

exit 0
