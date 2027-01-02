# Security audit — 2027-01-02

CISO-style review of this dotfiles repository and the machines it bootstraps.

## Scope and method

- **Assets:** the public repo and its CI; the bootstrap/upgrade path; secrets and
  credentials on managed machines; SSH and tailnet access; AI coding agents
  (Claude Code, Pi, omp) and their hooks, extensions, skills, and allow rules;
  user macOS/Linux hosts.
- **Threat actors:** an attacker who controls a dependency, an upstream release,
  a cloned third-party repo, an agent prompt, or a local unprivileged account.
- **Out of scope:** 1Password account security, Apple/OS zero-days, physical
  access, network cryptography.
- **Method:** read `install.sh`, `lib/*.sh`, `.github/workflows/*`,
  `.pre-commit-config.yaml`, `.gitleaks.toml`, `claude/`, `pi/`, `omp/`,
  `ssh/`, `gitconfig`, `bin/*`; exercised install phases with sandboxed HOMEs
  (`lib/test-install.sh`); scanned with gitleaks 8.30.1.

## Summary

The repo already had strong controls: pinned and SHA-256-checked mise, 7-day
release-age gates across package managers, a machine-local overlay for private
names, `permissions: contents: read` CI on `pull_request` (no fork secrets),
per-host SSH keys with default host-key checking, and secret-path deny lists in
two harnesses. The main risks were an agent allow-list that skipped prompts for
code-execution commands, unverified remote installer scripts, gaps in the
secret-store deny lists, and unpinned third-party code running in-process.

## Findings

| #   | Severity | Finding                                                                                                                                  | Evidence                                                | Status                                                                                                                                |
| --- | -------- | ---------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| 1   | High     | `uv *`, `npm *`, `pnpm *`, `find *` allow rules skipped the auto-mode classifier for code-execution forms under `defaultMode: auto`      | `claude/settings.json` allow list                       | **Fixed** — exec-capable globs removed; classifier now reviews them                                                                   |
| 2   | High     | Homebrew, oh-my-zsh and rustup installer scripts were fetched at mutable URLs and run without a checksum                                 | `lib/brew.sh`, `lib/runtimes.sh`                        | **Fixed** — pinned commit + SHA-256 verified before execution; dry-run no longer downloads                                            |
| 3   | High     | Credential files outside the deny list and guard (`opencode/auth.json`, Claude credentials, gcloud, kube, codex, dotfiles-local overlay) | `claude/settings.json`, `claude/hooks/bash-guard.sh`    | **Fixed** — denied in both layers, covered by tests                                                                                   |
| 4   | Medium   | `bash-guard.sh` missed directory-level `~/.ssh` access and non-`.local` `.env.production` files                                          | `claude/hooks/bash-guard.sh`                            | **Fixed** — boundary-aware `.ssh`/`.aws`/gcloud patterns; all `.env*` except example/sample/template                                  |
| 5   | Medium   | Project `.claude/rules/*.md` from any cloned repo was injected into Pi's system prompt                                                   | `pi/extensions/claude-rules.ts`                         | **Fixed** — only `github.com/itsmeduncan/` (or `CLAUDE_RULES_TRUST_ANY=1`); untrusted rules ignored                                   |
| 6   | Medium   | CI downloaded shellcheck/shfmt without checksums; actions pinned to mutable tags                                                         | `.github/workflows/ci.yml`                              | **Fixed** — release SHA-256 verified; actions pinned to commit SHAs                                                                   |
| 7   | Medium   | Pi npm packages unpinned; omp auto-updated itself in-process near secrets                                                                | `pi/settings.json`, `omp/config.yml`                    | **Partly fixed** — omp `update.auto: false`; Pi packages still unversioned, rely on 7-day npm gate + `ignore-scripts`                 |
| 8   | Medium   | vim-plug and tmux plugins install at unpinned HEAD with no lock file                                                                     | `vimrc`, `lib/runtimes.sh`, `tmux.conf`                 | **Open** — pin commits or drop the legacy Vim config                                                                                  |
| 9   | Medium   | Secret-bearing files/dirs created world-readable (`opencode/auth.json` 0644/0755, backup files)                                          | `lib/agents.sh`, `lib/_common.sh`                       | **Fixed** — auth dir 0700/file 0600; backups chmod 700/600                                                                            |
| 10  | Medium   | `.gitleaks.toml` allowlisted entire vendored trees for every rule                                                                        | `.gitleaks.toml`                                        | **Fixed** — allowlists scoped to `generic-api-key` and `curl-auth-user`; other rules scan vendored trees (verified with a test token) |
| 11  | Medium   | Vendored `turnstile-spin` `persist-skill.sh` re-clones Cloudflare skills at HEAD                                                         | `agents/skills/turnstile-spin/scripts/persist-skill.sh` | **Open** — vendored script; pin commit + checksum before use                                                                          |
| 12  | Low      | Firewall enabled without stealth mode; Homebrew Postgres runs locally                                                                    | `lib/macos.sh`, `Brewfile`                              | **Open** — decide stealth mode/Postgres auth per machine preference                                                                   |
| 13  | Low      | `.pre-dotfiles.*` backups kept indefinitely                                                                                              | `lib/_common.sh`                                        | **Fixed (permissions)** — backups are 0700/0600; retention remains manual                                                             |
| 14  | Low      | Predictable `/tmp` weather cache and status-line escape injection                                                                        | `bin/weather`, `claude/statusline.sh`                   | **Fixed** — cache under `~/.cache/dotfiles` 0700 with `mktemp`; control bytes stripped, `%s` output                                   |
| 15  | Low      | Untracked `.claude/settings.local.json` allows `Read(~/.config/**)`                                                                      | machine-local file                                      | **Mitigated** — `Read(~/.config/dotfiles-local/**)` deny added; trim the local grant by hand                                          |

## Accepted risks and tradeoffs

- **Auto mode with `skipAutoPermissionPrompt: true`** stays on for continuous
  work. The compensating control is that no allow rule can execute arbitrary
  code; those commands go through the classifier.
- **Public repo:** private host names, accounts, and MCP URLs live only in the
  untracked overlay; gitleaks still scans tracked files.
- **SSH:** on-disk key for tailnet hosts (the 1Password agent locks mid-session),
  passphrase optional, `ControlMaster` sockets per host. Default host-key
  checking is restored; `accept-new` is gone.
- **Package-manager gates:** 7-day release age for npm/pnpm/uv/bun/mise;
  Homebrew has no equivalent and upgrades are explicit via `--upgrade`.
- **CI:** fork PRs get read-only tokens and no secrets; Tier-2 runs untrusted
  PR code on an ephemeral macOS runner.

## Top actions

1. Pin the Pi npm packages in `pi/settings.json` to exact versions and review
   updates from the weekly workflow.
2. Pin tmux plugins (and vim-plug plugins, or retire `vimrc`) to commits, as
   Neovim already does with `lazy-lock.json`.
3. Pin `persist-skill.sh` clone to a commit + checksum.
4. Decide on firewall stealth mode and local Postgres auth for macOS hosts.
5. Trim the machine-local `.claude/settings.local.json` grant to
   `~/.config/**`; the new deny covers the overlay, but narrower is better.

## Verification

- `claude/hooks/test-hooks.sh` — new guard cases block secret paths and allow
  `.env.example`; all pass.
- `lib/test-install.sh` — backups are 0600/0700, seeded auth is 0600/0700,
  installer dry-runs and phase behavior pass.
- `gitleaks dir --config .gitleaks.toml` — no leaks; a synthetic GitHub token
  in `agents/skills/cloudflare/` is still detected, so the vendored allowlist is
  no longer global.
- `pre-commit run --all-files` — all hooks pass with vendored whitespace
  exclusions.
