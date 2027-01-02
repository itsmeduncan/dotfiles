#!/bin/bash
# AI agent configs: Claude Code, opencode, and the shared skills directory
# consumed by Claude, Codex, opencode, pi, and omp.
# shellcheck source=lib/_common.sh
. "$DOTFILES_DIR/lib/_common.sh"

# Tool roots that consume the shared agents/skills/ tree.
_AGENT_SKILL_ROOTS=(
  "$HOME/.claude/skills"
  "$HOME/.agents/skills"
  "$HOME/.pi/agent/skills"
  "$HOME/.omp/agent/skills"
)

# Pi extensions that omp also loads. omp implements the legacy Pi extension
# API, so these share one implementation; the rest are Pi-only because omp has
# native equivalents (footer git state, rules, memory) or events omp lacks.
_OMP_SHARED_EXTENSIONS=(bash-guard forge-session auto-format local-providers claude-rules)

agents_run() {
  # Shared skills — one source, multiple consumers.
  for root in "${_AGENT_SKILL_ROOTS[@]}"; do
    link "$DOTFILES_DIR/agents/skills" "$root"
  done

  # opencode auth seed (placeholder; user replaces with real keys).
  # NOT symlinked — auth.json holds secrets and lives outside the repo. The
  # file is created 0600 in a 0700 directory; existing files are tightened too.
  local opencode_auth="$HOME/.local/share/opencode/auth.json"
  if [ ! -f "$opencode_auth" ]; then
    if [ "${CHECK_MODE:-0}" = "1" ]; then
      warn "opencode auth.json missing — will be seeded on next install"
    elif [ "${DRY_RUN:-0}" = "1" ]; then
      would "seed ~/.local/share/opencode/auth.json with lm-studio placeholder"
    else
      mkdir -p "$HOME/.local/share/opencode"
      chmod 700 "$HOME/.local/share/opencode" 2>/dev/null || true
      (
        umask 077
        cat >"$opencode_auth" <<'EOF'
{
  "lm-studio": {
    "type": "api",
    "key": "sk-local"
  }
}
EOF
      )
      chmod 600 "$opencode_auth" 2>/dev/null || true
      ok "seeded opencode auth.json with lm-studio placeholder"
    fi
  elif [ "${CHECK_MODE:-0}" != "1" ] && [ "${DRY_RUN:-0}" != "1" ]; then
    chmod 600 "$opencode_auth" 2>/dev/null || true
  fi

  # Pi (earendil-works/pi) profile-wide config.
  # Only non-secret, reproducible config is tracked. auth.json and mcp.json hold
  # secrets (API keys / MCP bearer tokens) and stay machine-local; the Anthropic
  # key resolves from 1Password via models.json.
  link "$DOTFILES_DIR/pi/models.json" "$HOME/.pi/agent/models.json"
  link "$DOTFILES_DIR/pi/settings.json" "$HOME/.pi/agent/settings.json"
  # One instruction file for every harness: claude/CLAUDE.md is loaded by Claude
  # Code as ~/.claude/CLAUDE.md and by Pi as ~/.pi/agent/AGENTS.md. Pi reads
  # "AGENTS.md" here and would otherwise need a second copy to keep in step.
  link "$DOTFILES_DIR/claude/CLAUDE.md" "$HOME/.pi/agent/AGENTS.md"
  link "$DOTFILES_DIR/pi/themes/jellybeans-oled.json" "$HOME/.pi/agent/themes/jellybeans-oled.json"
  # Extensions: rules loader, formatter, the Claude-hook adapters (bash guard,
  # forge session), the memory-capture nudge, footer git state and the overlay
  # providers — Pi's side of claude/hooks/ and claude/rules/.
  link "$DOTFILES_DIR/pi/extensions" "$HOME/.pi/agent/extensions"
  link "$DOTFILES_DIR/pi/agents" "$HOME/.pi/agent/agents"
  # Prompt templates become slash commands (/handoff), the Pi side of the
  # recurring workflows the skills do not already cover.
  link "$DOTFILES_DIR/pi/prompts" "$HOME/.pi/agent/prompts"

  # omp (oh-my-pi) profile-wide config. omp never reads ~/.pi/agent, so it gets
  # its own links; the instruction file, rules, agents, skills and the
  # Pi-compatible extensions are shared with Pi/Claude. Machine-local files
  # (APPEND_SYSTEM.md, models.local.json, mcp.json, secrets.yml) stay untracked.
  link "$DOTFILES_DIR/omp/config.yml" "$HOME/.omp/agent/config.yml"
  link "$DOTFILES_DIR/omp/models.yml" "$HOME/.omp/agent/models.yml"
  link "$DOTFILES_DIR/claude/CLAUDE.md" "$HOME/.omp/agent/AGENTS.md"
  link "$DOTFILES_DIR/claude/rules" "$HOME/.omp/agent/rules"
  link "$DOTFILES_DIR/pi/agents" "$HOME/.omp/agent/agents"
  link "$DOTFILES_DIR/omp/commands" "$HOME/.omp/agent/commands"
  link "$DOTFILES_DIR/omp/themes/jellybeans-oled.json" "$HOME/.omp/agent/themes/jellybeans-oled.json"
  for _ext in "${_OMP_SHARED_EXTENSIONS[@]}"; do
    link "$DOTFILES_DIR/pi/extensions/$_ext.ts" "$HOME/.omp/agent/extensions/$_ext.ts"
  done

  # Claude Code profile-wide config.
  link "$DOTFILES_DIR/claude/CLAUDE.md" "$HOME/.claude/CLAUDE.md"
  link "$DOTFILES_DIR/claude/settings.json" "$HOME/.claude/settings.json"
  link "$DOTFILES_DIR/claude/agents" "$HOME/.claude/agents"
  link "$DOTFILES_DIR/claude/rules" "$HOME/.claude/rules"
  link "$DOTFILES_DIR/claude/hooks" "$HOME/.claude/hooks"
  link "$DOTFILES_DIR/claude/statusline.sh" "$HOME/.claude/statusline.sh"
}
