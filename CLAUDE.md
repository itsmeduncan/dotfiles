# Dotfiles

Personal dotfiles for macOS (Apple Silicon and Intel) and Linux. Managed by symlinks via `install.sh`.

## Setup

1. Clone the repo and run `./install.sh`. The [new machine checklist](docs/new-machine.md) covers prerequisites, the machine-local overlay restore, and post-install sign-ins
2. The script is a thin orchestrator over phase modules in `lib/` (preflight, brew, symlinks, mise, agents, runtimes, android, macos, ssh). It handles: Homebrew via `Brewfile` (bootstrap + casks + a small set of system tools; macOS), mise (all runtimes + CLI tools, declared in `mise.toml`; macOS and Linux), symlinks, SSH key + tailnet include, oh-my-zsh, tpm, rustup, Neovim plugins, macOS defaults, firewall, and Claude Code config. On Linux, `preflight`'s Xcode check, `brew`, `android`, and `macos` skip cleanly; `symlinks` links pnpm's XDG config on Linux; `mise` downloads the checksummed Linux release
3. Flags: `--dry-run` (preview), `--check` (drift audit, no changes; exits 1 on any warning), `--upgrade` (update mode: upgrade Brewfile packages and mise pins, refresh `.tool-versions` and `bootstrap-state.snapshot`, prune stale symlinks; offers cleanup in a terminal; not with `--check`), `--prune` (with `--upgrade`: run `brew bundle cleanup --force` and `mise prune --yes` without prompts), `--skip=`/`--only=` (phase selection; not both), `--snapshot` (write `bootstrap-state.snapshot`). Idempotent — already-satisfied work is skipped (`brew bundle --no-upgrade`: installed counts as satisfied). `link()` moves a real file or directory already at a target to `<target>.pre-dotfiles.<timestamp>` before it links. Unknown phase names exit 64.

## Structure

Files listed in `lib/symlinks.sh` (`_HOME_FILES`) get symlinked to `~/.<filename>` by `install.sh`; a dotfile such as `.editorconfig` links to `~/<filename>`. Broken symlinks in the managed home directories that point into this repo are removed on each symlinks run.

- **Shell:** `zshrc` (primary shell config, oh-my-zsh + Spaceship), `zprofile` (env vars, PATH). When `CLAUDECODE=1` (Claude Code's Bash tool snapshots this config), `zshrc` skips the human-only parts — Spaceship, autosuggestions, syntax highlighting, atuin, the tmux window hook, and the eza/bat/dust/btm aliases — so agents get stock coreutils. A `claude` function (the marked `claude-accounts` block) picks the Claude Code account by directory from the overlay's `claude-accounts` map (see "Machine-local overlay") (`<name> <directory> <config-dir>` per line, first match wins); outside every mapped directory it uses the default `~/.claude`. `claude-<name>` forces a mapped account and `claude-personal` the default. Each extra config dir is machine-local too. `zshrc` also exports `DOTFILES_LOCAL` and, when the overlay has `opencode.json`, `OPENCODE_CONFIG`.
- **SSH:** One key per git host (`~/.ssh/id_ed25519_<github|gitlab|codeberg|bitbucket>`): the ssh phase offers each host once (a 'no' is kept in `~/.local/state/dotfiles/ssh-git-hosts-declined`), writes `~/.ssh/config.d/git-<name>.conf` (the on-disk key, never the 1Password agent; a passphrase is stored in the Keychain), uploads the public key with `gh` or `glab` when logged in (otherwise copies it and opens the host's SSH-keys page), and verifies with `ssh -T`. `lib/test-ssh.sh` tests it in CI. `ssh/tailnet.conf` — settings for tailnet hosts (hosts tagged `tailnet` by the overlay's `ssh/tailnet-hosts.conf`, and `100.64.0.0/10`): the on-disk key instead of the 1Password agent (which locks mid-session), and `ControlMaster` connection reuse (~380 ms → ~20 ms per command). The ssh phase links it (and the overlay file, as `00-tailnet-hosts.conf`, when present) to `~/.ssh/config.d/` and prepends `Include ~/.ssh/config.d/*.conf` to `~/.ssh/config`, which stays untracked: this repo is public and that file holds host IPs.
- **Git:** `gitconfig` (aliases, delta pager, modern defaults), `gitignore` (global ignores including AI tools), `gitmessage` (commit template)
- **Editor:** `config/nvim/init.lua` (Neovim primary editor, lazy.nvim + LSP), `vimrc` (legacy Vim config with vim-plug), `.editorconfig` (cross-editor formatting)
- **Terminal:** `tmux.conf` (tmux with tpm, mouse, clipboard, Rex terminal overrides). The terminal is Rex (Superlogical, built on libghostty): an invite-only beta with no Homebrew cask, so the macos phase only checks for `/Applications/Rex.app` and prints the `rex terminfo setup` command when its `xterm-rex` entry is missing. Rex keeps its settings in the app and `~/.config/rex/init.lua` (key bindings); `lib/symlinks.sh` links `config/rex/init.lua` to that path when the repo carries one
- **Utilities:** `bin/weather`, `bin/battery`, `bin/pomodoro-status` (custom scripts used in tmux status bar)
- **Markdown:** nvim is the editor everywhere (`$EDITOR`); `glow` renders it in the terminal (`mdr` shell function — paged render, or no-arg cwd browser; `md` stays oh-my-zsh's `mkdir -p`). On macOS, `.md` files open in nvim (in a new Rex tab, through Rex's AppleScript `run command`) via `macos/open-in-neovim.applescript` — `lib/macos.sh` compiles it to `~/Applications/Open in Neovim.app` and points markdown at it with `duti`.
- **Yazi:** `config/yazi/` (keymap, theme, and yazi config — symlinked to `~/.config/yazi/`)
- **Bat:** `config/bat/config` (theme + style — symlinked to `~/.config/bat/config`)
- **Opencode:** `config/opencode/opencode.json` (opencode CLI agent config, including the public `aws-mcp` server through `uvx mcp-proxy-for-aws` — symlinked to `~/.config/opencode/`)
- **Shared skills:** `agents/skills/` (workflow skills shared across all AI tools — symlinked to `~/.agents/skills`, `~/.pi/agent/skills`, `~/.omp/agent/skills`, and `~/.claude/skills`). Plain directories only — no submodules, no cross-repo symlinks. Eleven locally authored workflow skills plus vendored Cloudflare/web-platform, AWS, and impeccable packs.
- **Claude Code:** `claude/CLAUDE.md` (profile-wide instructions — shared with Pi and omp, see below), `claude/settings.json` (permissions, plugins, hooks), `claude/agents/` (reusable agents), `claude/rules/` (global and path-scoped rules), `claude/hooks/` (lifecycle hooks; `bash-guard.sh` and `forge-session.sh` are also what Pi and omp run), `claude/statusline.sh`. `claude/skills` is a symlink → `../agents/skills`.
- **Codex / opencode:** profile-wide instructions for those tools live outside this repo (`~/.codex/AGENTS.md`; opencode would read `~/.config/opencode/AGENTS.md`, which is currently absent — opencode is configured only via `config/opencode/opencode.json`). Both consume the shared `agents/skills/` via the symlinks above.
- **Pi (earendil-works/pi):** `pi/models.json` (local LM Studio provider; Anthropic models are built-in, key resolved at runtime via `!op read` from 1Password), `pi/settings.json` (default model, packages, `codemode`, compaction, `quietStartup`, `hideThinkingBlock`, subagent model tiering via `subagents.agentOverrides`), `pi/prompts/` (slash commands — `handoff`), `pi/themes/jellybeans-oled.json` (custom OLED theme), `pi/extensions/` (TypeScript extensions — `claude-rules.ts` surfaces `.claude/rules/*.md` in the system prompt, `local-providers.ts` registers the overlay providers in `~/.pi/agent/models.local.json`, `auto-format.ts` is the Pi side of Claude's PostToolUse format hook: ruff/prettier/swiftformat/ktlint on edit/write, `bash-guard.ts` and `forge-session.ts` run the Claude hooks of the same names so both harnesses share one implementation, `memory-capture.ts` is the Stop-hook equivalent on `agent_settled`, `git-status.ts` adds dirty/ahead-behind to the footer) and `pi/agents/` (subagent definitions mirroring `claude/agents/` — `review`, `test`, `debug`, `pr`, `scaffold`, consumed by the `pi-subagents` package; `omp` reads the same files at `~/.omp/agent/agents`) are symlinked to `~/.pi/agent/` by the agents phase. `~/.pi/agent/AGENTS.md` is the same file as `claude/CLAUDE.md`, so Pi and Claude Code share one instruction set. Secrets stay out of the repo — `~/.pi/agent/auth.json` (API keys) and `~/.pi/agent/mcp.json` (MCP bearer tokens) are machine-local and never tracked; `~/.pi/agent/npm/` and `~/.pi/agent/sessions/` (plus `~/.pi/context-mode/`) are generated runtime state, also untracked.
- **omp (oh-my-pi):** `omp/config.yml` (model roles — `default`/`task`: deepseek-v4.1-flash-1214 high, `smol`: deepseek-v4.1-flash low, `tiny`: qwen3.7-flash low, `slow`/`plan`: claude-sonnet-5.6 high; `jellybeans-oled` theme, nerd symbols; concise UI — `personality: none`, `hideThinkingBlock`, `display.toolActivity: concise`, no intent tracing, quiet startup; local memory + autolearn; task delegation — `eager: preferred`, effort and per-call model exposed, resolved-model badges, per-agent model overrides: `debug`/`review`/`security-reviewer` → `@slow`, `pr` → `@smol`, `test`/`scaffold` → `@default`), `omp/models.yml` (Anthropic key via `!op read` from 1Password; local LM Studio provider with discovery), `omp/themes/jellybeans-oled.json` (the OLED theme with omp's status-line and mode tokens), `omp/commands/handoff.md` (`/handoff`). The agents phase links them into `~/.omp/agent/`: `AGENTS.md` is the same `claude/CLAUDE.md`, `skills` is `agents/skills`, `rules` is `claude/rules`, `agents` is `pi/agents`, and the Pi extensions omp also loads (`bash-guard`, `forge-session`, `auto-format`, `local-providers`, `claude-rules`) are linked individually into `~/.omp/agent/extensions/`. omp updates itself in `~/.local/bin/omp` (not mise).
- **Tool versions:** `mise.toml` (all language runtimes + most CLI tools, pinned — symlinked to `~/.config/mise/config.toml`); `.tool-versions` (asdf format, runtimes only — generated by `bin/sync-tool-versions`, CI-checked for drift); `bootstrap-state.snapshot` (last-known-good system state, written by `./install.sh --snapshot`)
- **Homebrew:** `Brewfile` (declarative manifest for everything brew-managed; postgresql pinned `@18`)
- **Installer:** `install.sh` (orchestrator) + `lib/*.sh` (phase modules; `lib/_common.sh` has the `log`/`warn`/`ok`/`link`/`run` helpers)
- **CI / quality gates:** `.github/workflows/ci.yml` (Tier-1 lint on Ubuntu: `bin/lint-shell` over every first-party script, the sync-main, hook, ssh and install-phase behavior tests, JSON, `.tool-versions`, prettier, gitleaks with release digests verified for shellcheck/shfmt; plus a Linux install smoke job; Tier-2 e2e install on macOS including runtimes for every PR, every push to master and weekly, failing on any install warning), `.github/workflows/updates.yml` (weekly `bin/check-updates` report), `.pre-commit-config.yaml` (shellcheck, shfmt, prettier, gitleaks, `.tool-versions` sync; vendored skills excluded from whitespace hooks; the mise phase installs the hook), `.gitleaks.toml` (extends the default ruleset; allowlists the vendored Cloudflare skill docs, whose samples carry placeholder credentials). GitHub Actions are pinned by commit SHA, and `mise` downloads are SHA-256 verified for macOS and Linux
- **Installer behavior tests:** `lib/test-install.sh` (flag parsing, `link()` check/backup/missing-source cases, symlink pruning, snapshot output, runtimes failure handling, mise pre-commit fallback, upgrade dry-run) and `lib/test-ssh.sh` run in Tier-1. `docs/new-machine.md` is the new-device checklist
- **Package managers (supply-chain hygiene for project-level installs):** `npmrc` (npm — min release age, no scripts; GitHub Packages auth as `${NODE_AUTH_TOKEN}`, exported by the untracked `~/.bootstrap/env.sh`, because `~/.npmrc` is a symlink into this public repo), `bunfig.toml` (bun — min release age), `config/uv/uv.toml` (uv — exclude-newer), `config/pnpm/config.yaml` (pnpm 11+ — `minimumReleaseAge`; pnpm 12 ignores the old `rc` setting), and `[settings] minimum_release_age` in `mise.toml` (mise-managed tools)
- **Scripts:** `bin/weather`, `bin/battery`, `bin/pomodoro-status` (symlinked to `~/.dotfiles/bin/`, used in tmux status bar), `bin/sync-tool-versions` (regenerate `.tool-versions` from `mise.toml`)
- **Other:** `gemrc`, `psqlrc`, `README.md` (install, CI, reproducibility, and the full keybinding reference), `CHANGELOG.md` (Keep-a-Changelog format), `LICENSE`, `AGENTS.md` (symlink → `CLAUDE.md` — this file is the single source of truth)

## Key tools

- **Shell:** zsh + oh-my-zsh + Spaceship Prompt + zsh-autosuggestions + zsh-syntax-highlighting
- **Primary dependency manager:** mise — all language runtimes (Node, Python, Ruby, Go, Java, Bun) AND most CLI tools (neovim, eza, bat, ripgrep, fd, zoxide, fzf, delta, direnv, gh, lazygit, pre-commit, uv, pnpm, just, jq, yq, hyperfine, dust, bottom, tokei, awscli, terraform, opencode, swiftlint, atuin, glow, `npm:@mariozechner/pi-coding-agent`). Versions pinned in `mise.toml` at the repo root. Upgrade with `mise upgrade --bump`.
- **Homebrew (`/opt/homebrew`):** secondary, declared in `Brewfile`. Used only for: mise itself (bootstrap), GUI casks, tmux, zsh plugin assets, postgresql@18 (pinned — data dir is version-specific), watchman, system networking tools (mosh, nmap, wget), tlrc (the `tldr` client), yazi, git-absorb, duti (sets the macOS default markdown app), cocoapods (ruby gem).
- **AI:** omp (oh-my-pi) and Pi (self-updating in `~/.local/bin`), opencode (CLI agent), lm-studio (local LLMs)
- **Go:** GOPATH at `$HOME/Projects/`
- **Rust:** rustup (installed by `install.sh` if missing)
- **Env management:** direnv
- **Modern CLI:** eza (ls), bat (cat), ripgrep (grep), fd (find), zoxide (cd), fzf (fuzzy finder), delta (git diffs), lazygit, yazi (file manager), dust (du), bottom (top), tokei (code stats), hyperfine (benchmarks), tlrc (`tldr` pages), glow (markdown renderer), mosh (remote shell), wget
- **Shell history:** atuin (SQLite-backed, fuzzy-searchable, per-directory filtering)
- **Dev tools:** uv (Python packaging), pnpm (Node packaging), jq/yq (JSON/YAML), watchman (file watching), just (command runner), PostgreSQL (database)
- **Mobile:** cocoapods, swiftlint (iOS); Android SDK + commandlinetools (Android)
- **Cloud & infra:** awscli, terraform, gcloud-cli (Google Cloud CLI)
- **Networking:** mosh, nmap
- **GUI apps (casks):** OrbStack, 1Password + 1Password CLI, Slack, Notion, Obsidian, Tailscale, LM Studio, gcloud-cli, KeepingYouAwake, Visual Studio Code (the cask links the `code` CLI), MesloLGS Nerd Font (supplies the glyphs the tmux status bar and nvim devicons rely on), Android commandlinetools
- **Git workflow:** gh (GitHub CLI), pre-commit (hook framework), git-absorb (auto-fixup commits)

## Git config highlights

- `delta` as pager with side-by-side diffs
- `pull.rebase = true` — no merge commits on pull
- `push.autoSetupRemote = true` — no `-u origin` needed on first push
- `merge.conflictstyle = zdiff3` — better conflict markers
- `rerere.enabled = true` — remembers conflict resolutions
- `rebase.autosquash = true` + `updateRefs = true` — modern rebase defaults
- `diff.algorithm = histogram` — better diffs for moved code
- `fetch.prune = true` — auto-cleanup stale remote branches
- `init.defaultBranch = main`
- SSH commit signing via 1Password's `op-ssh-sign` — signer wired in tracked config, signing itself is **opt-in per machine** via `~/.gitconfig.local` (loaded through `includeIf`, safe if missing)
- Aliases: `st`, `co`, `ci`, `bl`, `br`, `d`, `dp`, `dw`, `ds`, `f`, `p`, `ffm`, `l`, `lg`, `su`, `suf`, `undo`, `amend`, `wip`, `cleanup`, `absorb`

## Neovim

Primary editor (`nvim`). Config at `config/nvim/init.lua`, symlinked to `~/.config/nvim/`.

- Plugin manager: lazy.nvim (auto-bootstrapped)
- Colorscheme: jellybeans.vim
- LSP: Mason (auto-install) + native vim.lsp — pyright (Python), ts_ls (TypeScript/JS), kotlin_language_server (Kotlin), lua_ls (Lua), sourcekit (Swift via Xcode)
- Completion: blink.cmp
- Fuzzy finder: fzf-lua (`<C-p>` files, `<leader>f` grep, `<leader>b` buffers)
- Treesitter: syntax highlighting, text objects
- Git: vim-fugitive (`<leader>gs` status, `<leader>gd` diff, `<leader>gp` push), gitsigns.nvim (gutter signs, hunk staging, inline blame)
- Formatting: conform.nvim (format-on-save: ruff, prettier, stylua, swiftformat, ktlint)
- Linting: nvim-lint (async: ruff, swiftlint)
- Diagnostics: trouble.nvim (`<leader>xx` workspace, `<leader>xd` document)
- File explorer: oil.nvim (`<leader>e`, `-`)
- Motion: flash.nvim (`s` jump, `S` treesitter select)
- Bookmarks: harpoon (`<leader>a` add, `<leader>1..4` jump)
- Editing: Comment.nvim (toggle comments), nvim-surround (surround text objects)
- Status line: lualine.nvim (jellybeans theme)
- Tmux integration: vim-tmux-navigator (`C-h/j/k/l` pane navigation)
- Utilities: snacks.nvim (dashboard, notifier, indent guides, word highlight, terminal — `<leader>d` delete buffer, `<leader>tt` terminal)
- Icons: nvim-web-devicons
- Keybinding discovery: which-key.nvim
- Markdown: render-markdown.nvim (inline styled headings/code/checkboxes, `,mr` toggle) + markdown-preview.nvim (live browser preview with synced scroll, `,mp` toggle; prebuilt server binary, no node build)
- Personal notes: obsidian.nvim (Obsidian-style vault at `~/notes/`, `,ww` quick switch, `,wt` today's daily, `,wn` new, `,wf` grep, `,wb` backlinks) — plain markdown with `[[wikilinks]]` and frontmatter, ingestible by local LLMs
- Lua LSP: lazydev.nvim
- Config: `<leader>r` edit, `<leader>R` reload
- AI assistant: `nickjvandyke/opencode.nvim` (`<leader>o` to open)
- Key leader: `,`

## Tmux

Managed by tpm (tmux plugin manager). Config at `tmux.conf`.

- Plugins: tmux-sensible (sensible defaults), tmux-yank (clipboard integration), tmux-pomodoro-plus (Pomodoro timer)
- Rex terminal support: RGB color override for `xterm-rex`, passthrough enabled
- Vim-style pane navigation (`C-h/j/k/l`) via vim-tmux-navigator integration
- Status bar: session name (turns amber while prefix is armed), window tabs, weather, battery (red when low), date/time
- Quick Claude Code pane: `prefix C` (30% right split)
- Popups: `prefix g` (lazygit, 90%), `prefix f` (fzf session switcher, 40%), `prefix m` (glow markdown browser at the pane path, 80% — overrides default mark-pane)
- Pomodoro (tmux-pomodoro-plus): `prefix p` start/pause, `prefix P` cancel, `prefix _` skip, `prefix e` restart, `prefix C-p` menu, `prefix M-p` custom duration (25/5/4/25 min defaults); countdown is always shown in the status bar (via `bin/pomodoro-status`, which renders a ` 🍅 --` placeholder when idle), desktop notifications off. Note: `prefix p` overrides tmux's default previous-window.
- Vi copy mode with pbcopy integration

## Claude Code

Profile-wide config stored in `claude/`, symlinked to `~/.claude/` by `install.sh`.

- **`claude/CLAUDE.md`** — Profile-wide instructions (coding preferences, conventions). Universal rules loaded every session.
- **`claude/settings.json`** — Permissions: `allow` holds read-only commands and routine local git writes only (no `git *`, `gh *`, `mise *`, `brew *`: an allow rule skips the auto-mode classifier, and those forms run arbitrary code); `deny` blocks reading secret files (`~/.ssh`, `~/.bootstrap`, `~/.claude.json`, `.env`, `~/.pi/agent/{auth,mcp}.json`, `~/.omp/agent/{agent.db,mcp.json,secrets.yml,models.local.json}`) and `rg --pre`; `ask` covers `gh gist/secret/repo edit` and any Edit inside the live dotfiles checkout (its files run at every shell start and session, and their undotted names are not auto-mode protected paths: edit in a worktree, land through a PR). `defaultMode: auto` (continuous execution), status line, hooks (`SessionStart` forge call shapes, `UserPromptSubmit` context guard, `PreToolUse` Bash guard, `PostToolUse` auto-format on Edit/Write, `Stop` memory capture, plus the impeccable detector hooks on SessionStart, Edit/Write and Stop), `autoMode.environment` (tells the auto-mode classifier that the itsmeduncan org is the user's own and every other org is shared; the overlay's `managed-settings.json` adds the user's other orgs, git remotes, tailnet hosts and MCP services, to cut false denials without over-trusting), `cleanupPeriodDays: 90` (keeps transcripts long enough to audit usage), `effortLevel` for each model (no `model` pin: Claude Code's default model applies), `theme: auto`, `autoCompactEnabled`, `tui: fullscreen`, `skipAutoPermissionPrompt`, `agentPushNotifEnabled`, and enabled plugins — language servers only (`swift-lsp`, `rust-analyzer-lsp`, `clangd-lsp`). Workflow/agent plugin packs are deliberately off: they inject their own hooks, agents, and mandatory `CLAUDE.md` boilerplate, which duplicated the local skills and added per-turn noise.
- **`claude/rules/`** — Rules files (linked to `~/.omp/agent/rules` too; omp reads `globs`, `description` and `alwaysApply` while Claude reads `paths`). `changes.md` has no `paths` and is `alwaysApply: true`: one directive from dg lands as one branch and one change, split only for a named external blocker. The rest are path-specific rules loaded only when working with matching files:
  - `python.md` — Python conventions (uv, ruff, pyright, pytest). Triggers on `*.py`, `pyproject.toml`
  - `typescript.md` — TypeScript/Node conventions (pnpm, prettier, eslint). Triggers on `*.ts`, `*.tsx`, `package.json`
  - `swift.md` — iOS conventions (SwiftUI, swiftlint, swiftformat). Triggers on `*.swift`
  - `kotlin.md` — Android conventions (Compose, ktlint, Gradle). Triggers on `*.kt`, `*.gradle.kts`
  - `terraform.md` — Infra conventions. Triggers on `*.tf`
- **`claude/agents/`** — Reusable agents with tool restrictions:
  - `review.md` — Code review (read-only: Read, Grep, Glob, Bash)
  - `test.md` — Write tests (Read, Grep, Glob, Bash, Edit, Write; high effort)
  - `debug.md` — Diagnose and fix bugs (Read, Grep, Glob, Bash, Edit; high effort)
  - `pr.md` — Create pull requests (read-only: Read, Grep, Glob, Bash)
  - `scaffold.md` — Bootstrap new projects (Read, Grep, Glob, Bash, Write, Edit)
  - `impeccable-*.md` — five helpers installed with the impeccable skill (asset producer, documenter, finish reviewer, manual edit applier, motion reviewer)
- **`claude/skills/` → `agents/skills/`** (symlink) — Workflow skills shared across Claude, Codex, opencode, pi, and omp. Every entry is a plain tracked directory: no submodules, no symlinks out of the repo, so a fresh clone is the complete set. Use `ls agents/skills/` for the live inventory. Four categories:
  - **Local skills** (authored in this repo; `sync-main` runs its tested `sync-main.sh` in one call, with `--dry-run` to preview): `audit`, `code-review`, `cross-platform-review`, `deep-review`, `doc-sync`, `fix-ci`, `fix-pipeline`, `release`, `sync-docs`, `sync-main`, `unstick`.
  - **Vendored Cloudflare / web-platform skills** (from `cloudflare/skills`): `cloudflare` (umbrella platform skill), `cf-cli`, `wrangler`, `workers-best-practices`, `workers-development`, `workers-profiling`, `frameworks-on-cloudflare`, `nextjs-on-cloudflare`, `cloudflare-app-bootstrap`, `agents-sdk`, `artifacts`, `durable-objects`, `flagship`, `programmable-flow-protection`, `sandbox-sdk`, `sandbox-stable`, `sandbox-next`, `sandbox-migrate-to-next`, `basin`, `k2`, `gateway-workers`, `cloudflare-email-service`, `cloudflare-one`, `cloudflare-one-migrations`, `turnstile-spin`, `web-perf`.
  - **Vendored AWS skills** (written by the AWS CLI agent setup; each has an `.aws-skill-metadata` file): `amazon-bedrock`, `aws-*` (23 skills: AI/ML, Amplify, auth, billing, CDK, CDK Blocks, CloudFormation, compute, containers, database, deployment, IAM, investigation, messaging, networking, observability, the JS/Python/Swift SDKs, security, serverless, storage, Well-Architected review), `launch-with-aws`, `ocr-document-processing-skill`, `signing-in-to-aws`.
  - **Vendored design skill** (from impeccable): `impeccable` — design workflow with its own `scripts/impeccable`, references, and the five `claude/agents/impeccable-*.md` helpers; its Claude hooks live in `claude/settings.json` with `$HOME` paths.
- **`claude/statusline.sh`** — Custom status line script (shows directory, git branch + dirty/ahead-behind markers, model, color-graded context usage, rate limits). Runs git with `GIT_OPTIONAL_LOCKS=0`, so a refresh never rewrites `.git/index` under an agent's commit.
- **`claude/hooks/`** — Lifecycle hooks:
  - Every hook reads exactly one JSON value from stdin (`jq -n input`), never to end-of-file: Claude Code sometimes keeps a hook's stdin open, and an EOF reader hangs until its timeout and fails open.
  - `bash-guard.sh` — PreToolUse (Bash) guard: blocks `pkill`/`killall` by name, skipped git hooks (`--no-verify`, `-c core.hooksPath=`), force pushes to main/master, and reads of secret stores (`~/.ssh`, `~/.bootstrap/env.sh`, `~/.pi/agent/{auth,mcp}.json`, `~/.omp/agent/{agent.db,mcp.json,secrets.yml,models.local.json}`, `.env`, cloud credentials), with a message that says what to do instead. The shared `bash-guard` extension (Pi and omp) replays path-tool reads through the same checks
  - `context-guard.sh` — UserPromptSubmit hook: once per 100k step above 400k context tokens (`CONTEXT_GUARD_TOKENS`), tells the model to finish, hand off and suggest a fresh session; reads only the transcript tail
  - `forge-session.sh` — SessionStart hook: in a repo whose origin matches a glob in the overlay's `claude/forge-session.json`, injects that file's context (the forge protocol pointer and call shapes, their only copy); silent with no overlay file
  - `auto-format.sh` — PostToolUse hook that auto-formats files after Edit/Write (ruff, swiftformat, ktlint, and the project's own `node_modules/.bin/prettier` — only inside a git repo that does not commit `node_modules`, searching no higher than the repo root; no `npx`)
  - `memory-capture.sh` — Stop hook that nudges a memory-capture pass (`add_memory` on any MCP server) at the end of a substantial session (skips read-only lookups and quick chats); keeps per-session state in `$TMPDIR` and scans only the transcript bytes added since the last Stop
  - `test-hooks.sh` — behavior tests for all of the above and the status line, run in CI (also under dash)

## Machine-local overlay

This repo is public, so nothing tracked names a private host, project, client or account. Config that needs those names lives in untracked files on each machine, read by tracked code that stays silent when a file is absent. A fresh clone works without any of them; it only lacks the private parts. Root: `$DOTFILES_LOCAL` (default `~/.config/dotfiles-local`, exported by `zshrc`).

| Overlay file                   | Read by                                                                                                                                         | Holds                                                                                                                                                        |
| ------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `claude-accounts`              | `claude` function in `zshrc`                                                                                                                    | `<name> <directory> <config-dir>` per line: which Claude Code account each directory uses                                                                    |
| `claude/CLAUDE.md`             | `@`-import at the end of `claude/CLAUDE.md`                                                                                                     | instructions that name private MCP servers and projects                                                                                                      |
| `claude/forge-session.json`    | `claude/hooks/forge-session.sh`                                                                                                                 | `{"origins": [globs], "context": "..."}`: forge repos and the context they get                                                                               |
| `claude/managed-settings.json` | Claude Code, after `sudo ln -sf "$DOTFILES_LOCAL/claude/managed-settings.json" "/Library/Application Support/ClaudeCode/managed-settings.json"` | extra `autoMode.environment` entries (own orgs, remotes, tailnet hosts, services); entries combine with `claude/settings.json` and apply to every config dir |
| `opencode.json`                | opencode, via `OPENCODE_CONFIG`                                                                                                                 | private MCP servers, merged over `config/opencode/opencode.json`                                                                                             |
| `ssh/tailnet-hosts.conf`       | ssh, linked by the ssh phase to `~/.ssh/config.d/00-tailnet-hosts.conf`                                                                         | `Host <tailnet names>` + `Tag tailnet`, which `ssh/tailnet.conf` matches                                                                                     |

Pi reads two machine-local files from its own `~/.pi/agent/`: `APPEND_SYSTEM.md` (built-in: appended to the system prompt) and `models.local.json` (`pi/extensions/local-providers.ts`: extra providers, `models.json` shape). omp reads its own machine-local files from `~/.omp/agent/`: `APPEND_SYSTEM.md`, `models.local.json` (through the same shared `local-providers.ts` extension), `mcp.json`, `secrets.yml`, and `agent.db` (stored credentials). `agent.db`, `mcp.json`, `secrets.yml` and `models.local.json` are in Claude's deny list and bash-guard's secret patterns.

## Conventions

- No secrets in dotfiles. Use `~/.bootstrap/env.sh` or direnv for secrets.
- AI tool artifacts (`.claude/`, `.cursor/`, `.aider*`, `.env`) are globally gitignored.
- Editor is `nvim` everywhere (shell, gitconfig). `vim` and `vi` are aliased to `nvim`.
- `.editorconfig` enforces 2-space indent (4 for Python/Go/Swift/Kotlin), LF line endings, UTF-8.
- Projects live in `~/Projects/src/github.com/<org>/<repo>`.
