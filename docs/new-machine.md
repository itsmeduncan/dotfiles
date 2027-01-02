# New machine checklist

Use this checklist to bring a new Mac (Apple Silicon or Intel) or Linux host to
the same state as the other devices. The tracked repo carries everything that
is not secret; the machine-local overlay and sign-in state come from 1Password.

## Before the install

1. Sign in to 1Password and enable the CLI (`op account add`, then `op signin`
   when asked). The Pi/omp model configs read the Anthropic key through
   `op read`, and git commit signing uses `op-ssh-sign`.
2. On macOS, install the Xcode Command Line Tools if `xcode-select -p` fails;
   `./install.sh` runs `xcode-select --install` for you.
3. On Linux, install the three prerequisites first:
   `sudo apt-get install -y curl git zsh` (or the equivalent for your distro).
   Install `tmux` too if you want the tmux plugin sync.
4. Restore the machine-local overlay from 1Password (it never goes in this
   public repo).

## The machine-local overlay

Files under `$DOTFILES_LOCAL` (default `~/.config/dotfiles-local`) hold private
host names, accounts and MCP URLs:

| Path                           | Purpose                                                                 |
| ------------------------------ | ----------------------------------------------------------------------- |
| `claude-accounts`              | `claude` shell function account map (`<name> <directory> <config-dir>`) |
| `claude/CLAUDE.md`             | private instructions imported at the end of `claude/CLAUDE.md`          |
| `claude/forge-session.json`    | forge repos and their SessionStart context                              |
| `claude/managed-settings.json` | extra `autoMode.environment` entries                                    |
| `opencode.json`                | private MCP servers, merged over the tracked opencode config            |
| `ssh/tailnet-hosts.conf`       | tailnet host names tagged for `ssh/tailnet.conf`                        |

Keep them in a 1Password secure note (or a private repository). After restoring
them on a new Mac, install the managed settings file:

```bash
sudo ln -sf "$HOME/.config/dotfiles-local/claude/managed-settings.json" \
  "/Library/Application Support/ClaudeCode/managed-settings.json"
```

Restore the agent auth files from 1Password too; they are never tracked:

- `~/.pi/agent/auth.json`, `~/.pi/agent/mcp.json`
- `~/.omp/agent/mcp.json`, `~/.omp/agent/secrets.yml`, `~/.omp/agent/models.local.json`, `~/.omp/agent/agent.db`
- `~/.bootstrap/env.sh` (shell secrets exported by `zshrc`)

## Install

```bash
git clone git@github.com:itsmeduncan/dotfiles.git
cd dotfiles
./install.sh
./install.sh --check
./install.sh --snapshot
```

On macOS, `./install.sh` runs `preflight`, `brew`, `symlinks`, `mise`,
`agents`, `runtimes`, `android`, `macos`, and `ssh`. On Linux, the macOS-only
phases (`preflight` Xcode check, `brew`, `android`, `macos`) skip cleanly; the
same `symlinks`, `mise`, `agents`, `runtimes`, and `ssh` phases run.

Run `./install.sh --only=ssh` in a terminal to create the per-host SSH keys.
The installer skips key prompts when stdin is not a terminal (for example
inside CI).

## After the install

- Sign in to `gh` and `glab` (`gh auth login`, `glab auth login`) so the SSH
  phase can upload the new keys, and to the desktop apps (Slack, Notion,
  Obsidian, Tailscale, LM Studio, VS Code, OrbStack).
- Set per-machine git commit signing in `~/.gitconfig.local` (the tracked
  `gitconfig` loads it through `includeIf`).
- Run `./install.sh --check` after an OS update. `./install.sh --snapshot`
  records the known-good state; `--snapshot --check` reports drift.

## Weekly update check

`.github/workflows/updates.yml` runs `bin/check-updates` every Monday and lists
outdated mise pins and Brewfile entries in the workflow summary. Apply them
with `./install.sh --upgrade` (add `--prune` to remove undeclared packages
without prompts), review the diff, and commit it.
