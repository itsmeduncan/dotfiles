/**
 * Claude Rules Extension
 *
 * Scans the project's .claude/rules/ folder for rule files and lists them
 * in the system prompt. The agent then uses the read tool to load specific
 * rules when they are relevant. This mirrors Claude Code's path-scoped rules
 * (claude/rules/{python,typescript,swift,kotlin,terraform}.md in dotfiles)
 * without needing Claude Code's built-in rule loader.
 *
 * Adapted from the pi-coding-agent examples/extensions/claude-rules.ts.
 */

import { execFileSync } from "node:child_process";
import * as fs from "node:fs";
import * as path from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

/**
 * Project .claude/rules files are attacker-controlled text in a cloned repo:
 * they end up in the system prompt. Only inject them from the user's own
 * GitHub org (the same trust boundary as Claude's autoMode.environment), or
 * when CLAUDE_RULES_TRUST_ANY=1 is set for a trusted local checkout.
 */
function isTrustedProject(cwd: string): boolean {
	if (process.env.CLAUDE_RULES_TRUST_ANY === "1") return true;
	try {
		const url = execFileSync("git", ["-C", cwd, "remote", "get-url", "origin"], {
			encoding: "utf8",
			stdio: ["ignore", "pipe", "ignore"],
		}).trim();
		return /github\.com[:/]itsmeduncan\//i.test(url);
	} catch {
		return false;
	}
}

/** Recursively find all .md files in a directory. */
function findMarkdownFiles(dir: string, basePath = ""): string[] {
	const results: string[] = [];
	if (!fs.existsSync(dir)) return results;

	for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
		const relativePath = basePath ? `${basePath}/${entry.name}` : entry.name;
		if (entry.isDirectory()) {
			results.push(...findMarkdownFiles(path.join(dir, entry.name), relativePath));
		} else if (entry.isFile() && entry.name.endsWith(".md")) {
			results.push(relativePath);
		}
	}
	return results;
}

export default function claudeRulesExtension(pi: ExtensionAPI) {
	let ruleFiles: string[] = [];

	pi.on("session_start", async (_event, ctx) => {
		const rulesDir = path.join(ctx.cwd, ".claude", "rules");
		ruleFiles = findMarkdownFiles(rulesDir);
		if (ruleFiles.length > 0 && !isTrustedProject(ctx.cwd)) {
			if (ctx.hasUI) {
				ctx.ui.notify(`Ignored ${ruleFiles.length} rule(s) in untrusted repo .claude/rules/`, "info");
			}
			ruleFiles = [];
			return;
		}
		if (ruleFiles.length > 0 && ctx.hasUI) {
			ctx.ui.notify(`Found ${ruleFiles.length} rule(s) in .claude/rules/`, "info");
		}
	});

	pi.on("before_agent_start", async (event) => {
		if (ruleFiles.length === 0) return;

		const rulesList = ruleFiles.map((f) => `- .claude/rules/${f}`).join("\n");
		return {
			systemPrompt:
				event.systemPrompt +
				`

## Project Rules (trusted origin)

The following project rules are available in .claude/rules/:

${rulesList}

When working on tasks related to these rules, use the read tool to load the relevant rule files for guidance.
`,
		};
	});
}
