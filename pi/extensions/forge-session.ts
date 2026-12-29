/**
 * Forge Session Extension
 *
 * In a repo hosted on a self-hosted forge, the SessionStart hook in Claude Code
 * puts that forge's workspace call shapes in front of the model. Pi has no
 * SessionStart hook, so this adapter runs the same script — the forge names and
 * the protocol text stay in the machine-local overlay, and the repo still names
 * no hosts — and appends its context to the system prompt for the session.
 *
 * Silent when the overlay has no config, when the cwd is not a git repo, or
 * when its origin matches none of the configured globs. The script decides.
 */

import { execFileSync } from "node:child_process";
import * as fs from "node:fs";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const HOOK = "forge-session.sh";
const TIMEOUT_MS = 5000;

function locate(dir: string, file: string): string | undefined {
  return [
    path.join(dir, "..", "..", "claude", "hooks", file),
    path.join(process.env.HOME ?? "", ".claude", "hooks", file),
  ].find((candidate) => candidate && fs.existsSync(candidate));
}

/** The hook's additionalContext for this cwd, or "" when it has nothing to say. */
function runHook(hook: string, cwd: string): string {
  let out: string;
  try {
    out = execFileSync("sh", [hook], {
      input: JSON.stringify({ cwd, hook_event_name: "SessionStart" }),
      encoding: "utf8",
      stdio: ["pipe", "pipe", "pipe"],
      timeout: TIMEOUT_MS,
    });
  } catch {
    return "";
  }
  if (!out.trim()) return "";
  try {
    const parsed = JSON.parse(out) as {
      hookSpecificOutput?: { additionalContext?: string };
    };
    return parsed.hookSpecificOutput?.additionalContext ?? "";
  } catch {
    return "";
  }
}

export default function forgeSessionExtension(pi: ExtensionAPI) {
  const dir = path.dirname(fileURLToPath(import.meta.url));
  let context = "";

  pi.on("session_start", async (_event, ctx) => {
    context = "";
    const hook = locate(dir, HOOK);
    if (!hook) return;
    context = runHook(hook, ctx.cwd);
  });

  pi.on("before_agent_start", async (event) => {
    if (!context) return;
    return { systemPrompt: `${event.systemPrompt}\n\n${context}` };
  });
}
