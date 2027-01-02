/**
 * Bash Guard Extension
 *
 * Pi has no approval prompt: every tool runs with the OS permissions of the pi
 * process. Claude Code covers that with two things — a PreToolUse hook on Bash
 * plus a `permissions.deny` list that its own Read tool honors. Pi has neither,
 * so this adapter enforces both sides from the one implementation in
 * claude/hooks/bash-guard.sh:
 *
 * - `bash` calls go to the hook as-is, exactly as Claude Code sends them.
 * - `read`/`grep`/`find`/`ls`/`edit`/`write` have no deny list to consult, so a
 *   path that names a secret store is replayed to the hook as a `cat` of that
 *   path and blocked when the hook blocks it. A cheap substring prefilter keeps
 *   the common case (an ordinary file read) free of a shell spawn; the hook
 *   stays authoritative, so `.env.example` is still allowed.
 *
 * One implementation, two harnesses: a rule added to the hook applies to both,
 * and claude/hooks/test-hooks.sh covers the rules for both.
 *
 * Fails open. A missing hook, a missing jq or a hook timeout must not wedge
 * every tool call.
 */

import { execFileSync } from "node:child_process";
import * as fs from "node:fs";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const HOOK = "bash-guard.sh";
const TIMEOUT_MS = 5000;

/** Tools that take a path rather than a command line. */
const PATH_TOOLS: Record<string, true> = {
	read: true,
	grep: true,
	find: true,
	glob: true,
	ast_grep: true,
	ls: true,
	edit: true,
	write: true,
};

/**
 * Substrings that could name a secret store the hook protects. Only used to
 * skip the shell spawn for ordinary paths; the hook decides.
 */
const RISKY = [
	".ssh/",
	".bootstrap/env",
	".pi/agent/auth",
	".pi/agent/mcp",
	".omp/agent/agent.db",
	".omp/agent/mcp.json",
	".omp/agent/secrets.yml",
	".omp/agent/models.local.json",
	".omp/profiles/",
	".config/gh/hosts",
	".netrc",
	".aws/credentials",
	".docker/config",
	".claude.json",
	".env",
];

/**
 * The hook next to this extension's real path (the repo checkout), then the
 * installed Claude Code location. Pi loads extensions through jiti, which may
 * keep the symlinked path, so both are candidates.
 */
function locate(dir: string, file: string): string | undefined {
	return [
		path.join(dir, "..", "..", "claude", "hooks", file),
		path.join(process.env.HOME ?? "", ".claude", "hooks", file),
	].find((candidate) => candidate && fs.existsSync(candidate));
}

type Verdict = { blocked: true; reason: string } | { blocked: false };

const ALLOWED: Verdict = { blocked: false };

function runHook(hook: string, command: string): Verdict {
	try {
		execFileSync("sh", [hook], {
			input: JSON.stringify({ tool_name: "Bash", tool_input: { command } }),
			encoding: "utf8",
			stdio: ["pipe", "pipe", "pipe"],
			timeout: TIMEOUT_MS,
		});
		return ALLOWED;
	} catch (error) {
		const failure = error as { status?: number; stderr?: string | Buffer };
		if (failure.status !== 2) return ALLOWED;
		const reason = String(failure.stderr ?? "").trim();
		return { blocked: true, reason: reason || "blocked by the bash guard" };
	}
}

function inputPath(input: unknown): string {
	const fields = (input ?? {}) as { path?: unknown; file_path?: unknown; dir?: unknown };
	for (const value of [fields.path, fields.file_path, fields.dir]) {
		if (typeof value === "string" && value) return value;
	}
	return "";
}

export default function bashGuardExtension(pi: ExtensionAPI) {
	const dir = path.dirname(fileURLToPath(import.meta.url));
	let hook: string | undefined | null = null;
	const resolve = () => {
		if (hook === null) hook = locate(dir, HOOK);
		return hook ?? undefined;
	};

	pi.on("tool_call", async (event) => {
		const name = String(event.toolName ?? "");
		const target = resolve();
		if (!target) return;

		if (name === "bash") {
			const command = String((event.input as { command?: unknown })?.command ?? "");
			if (!command) return;
			const verdict = runHook(target, command);
			if (verdict.blocked) return { block: true, reason: verdict.reason };
			return;
		}

		if (!PATH_TOOLS[name]) return;
		const filePath = inputPath(event.input);
		if (!filePath) return;
		if (!RISKY.some((needle) => filePath.includes(needle))) return;
		const verdict = runHook(target, `cat -- ${filePath}`);
		if (verdict.blocked) return { block: true, reason: verdict.reason };
	});
}
