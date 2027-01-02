/**
 * Behavior tests for the Pi extensions, with a stub ExtensionAPI.
 *
 * Run: mise x -- bun pi/tests/extensions.test.ts
 *
 * The extensions import only types from @earendil-works/pi-coding-agent, so they
 * load here without pi's package installed. The bash-guard and forge-session
 * cases drive the real Claude Code hooks, which are the rules' only
 * implementation; the hook harness (claude/hooks/test-hooks.sh) tests those
 * rules directly.
 */

import { execFileSync } from "node:child_process";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";

import bashGuard from "../extensions/bash-guard.ts";
import forgeSession from "../extensions/forge-session.ts";
import gitStatus from "../extensions/git-status.ts";
import memoryCapture from "../extensions/memory-capture.ts";

type Handler = (event: any, ctx: any) => unknown;

type Stub = {
	pi: any;
	fire: (name: string, event?: any, ctx?: any) => Promise<unknown>;
	sent: string[];
	status: Array<string | undefined>;
};

function stub(): Stub {
	const handlers = new Map<string, Handler[]>();
	const sent: string[] = [];
	const status: Array<string | undefined> = [];
	const pi = {
		on(name: string, fn: Handler) {
			handlers.set(name, [...(handlers.get(name) ?? []), fn]);
		},
		sendUserMessage(text: string) {
			sent.push(text);
		},
		registerTool() {},
		registerCommand() {},
		registerShortcut() {},
		registerFlag() {},
		registerProvider() {},
	};
	return {
		pi,
		sent,
		status,
		async fire(name, event = {}, ctx = {}) {
			let result: unknown;
			for (const fn of handlers.get(name) ?? []) result = await fn(event, ctx);
			return result;
		},
	};
}

const failures: string[] = [];
function check(name: string, ok: boolean) {
	if (ok) {
		console.log(`ok   ${name}`);
	} else {
		console.log(`FAIL ${name}`);
		failures.push(name);
	}
}

function tmpdir(): string {
	return fs.mkdtempSync(path.join(os.tmpdir(), "pi-ext-"));
}

// --- bash-guard: blocks what the Claude hook blocks ---------------------------
{
	const s = stub();
	bashGuard(s.pi);
	const guard = async (command: string) => s.fire("tool_call", { toolName: "bash", input: { command } }, {});

	const killed = (await guard("pkill -f vite")) as { block?: boolean; reason?: string } | undefined;
	check("bash-guard blocks pkill by name", killed?.block === true && /kill by name/.test(killed.reason ?? ""));

	check("bash-guard allows git status", (await guard("git status")) === undefined);
	check("bash-guard allows prose mention", (await guard("rg -n pkill src")) === undefined);
	check(
		"bash-guard ignores unknown tools",
		(await s.fire("tool_call", { toolName: "list_dir", input: { path: "/etc/hosts" } }, {})) === undefined,
	);

	// Pi has no Read() deny list, so the path tools are checked too. Assert the
	// invariant the adapter owns — a path tool gets the same verdict as the
	// equivalent `cat` — rather than restating which paths the hook blocks today.
	const verdict = (toolName: string, input: unknown) => s.fire("tool_call", { toolName, input }, {});
	const blocked = async (toolName: string, input: unknown) =>
		((await verdict(toolName, input)) as { block?: boolean } | undefined)?.block === true;

	const keyOk = await blocked("bash", { command: "cat ~/.ssh/id_ed25519" });
	check(
		"bash-guard gives a path tool the hook's verdict on a private key",
		(await blocked("read", { path: "/Users/x/.ssh/id_ed25519" })) === keyOk,
	);
	const authOk = await blocked("bash", { command: "cat ~/.pi/agent/auth.json" });
	check(
		"bash-guard gives a path tool the hook's verdict on agent auth",
		(await blocked("read", { path: "/Users/x/.pi/agent/auth.json" })) === authOk,
	);
	const ompOk = await blocked("bash", { command: "cat ~/.omp/agent/agent.db" });
	check(
		"bash-guard gives a path tool the hook's verdict on omp auth",
		(await blocked("read", { path: "/Users/x/.omp/agent/agent.db" })) === ompOk,
	);
	check("bash-guard allows an ordinary file read", (await verdict("read", { path: "/tmp/notes.md" })) === undefined);
	check(
		"bash-guard allows a .env.example read",
		(await verdict("read", { path: "proj/.env.example" })) === undefined,
	);
}

// --- memory-capture: nudges once, only after substantive work ----------------
{
	const s = stub();
	memoryCapture(s.pi);
	const settle = () => s.fire("agent_settled", {}, {});

	await s.fire("session_start", {}, {});
	await s.fire("tool_result", { toolName: "edit" }, {});
	await settle();
	check("memory-capture nudges after an edit", s.sent.length === 1 && /memory capture/.test(s.sent[0] ?? ""));

	await settle();
	check("memory-capture nudges only once", s.sent.length === 1);

	const quiet = stub();
	memoryCapture(quiet.pi);
	await quiet.fire("session_start", {}, {});
	await quiet.fire("tool_result", { toolName: "read" }, {});
	await quiet.fire("agent_settled", {}, {});
	check("memory-capture is silent on a short read-only session", quiet.sent.length === 0);

	const wrote = stub();
	memoryCapture(wrote.pi);
	await wrote.fire("session_start", {}, {});
	await wrote.fire("tool_result", { toolName: "mcp__commonplace_personal__add_memory" }, {});
	await wrote.fire("agent_settled", {}, {});
	check("memory-capture is silent after add_memory", wrote.sent.length === 0);
}

// --- forge-session: speaks only for the configured forge ---------------------
{
	const root = tmpdir();
	const repo = (name: string, origin: string) => {
		const dir = path.join(root, name);
		fs.mkdirSync(dir, { recursive: true });
		execFileSync("git", ["init", "-q", dir]);
		execFileSync("git", ["-C", dir, "remote", "add", "origin", origin]);
		return dir;
	};
	const forge = repo("forge", "user@forge.example.ts.net:git/example.git");
	const gh = repo("gh", "git@github.com:example-org/example-repo.git");

	process.env.DOTFILES_LOCAL = path.join(root, "local");

	const silent = stub();
	forgeSession(silent.pi);
	await silent.fire("session_start", {}, { cwd: forge });
	check(
		"forge-session is silent with no local config",
		!(await silent.fire("before_agent_start", { systemPrompt: "base" }, {}))?.hasOwnProperty("systemPrompt"),
	);

	fs.mkdirSync(path.join(root, "local", "claude"), { recursive: true });
	fs.writeFileSync(
		path.join(root, "local", "claude", "forge-session.json"),
		JSON.stringify({ origins: ["*forge.example*"], context: "read example-protocol" }),
	);

	const speaks = stub();
	forgeSession(speaks.pi);
	await speaks.fire("session_start", {}, { cwd: forge });
	const spoke = (await speaks.fire("before_agent_start", { systemPrompt: "base" }, {})) as
		| { systemPrompt?: string }
		| undefined;
	check("forge-session speaks in a forge repo", /example-protocol/.test(spoke?.systemPrompt ?? ""));
	check("forge-session keeps the system prompt", (spoke?.systemPrompt ?? "").startsWith("base"));

	const elsewhere = stub();
	forgeSession(elsewhere.pi);
	await elsewhere.fire("session_start", {}, { cwd: gh });
	const none = (await elsewhere.fire("before_agent_start", { systemPrompt: "base" }, {})) as
		| { systemPrompt?: string }
		| undefined;
	check("forge-session is silent in a GitHub repo", none === undefined);

	delete process.env.DOTFILES_LOCAL;
}

// --- git-status: dirty marker in the footer ---------------------------------
{
	const root = tmpdir();
	execFileSync("git", ["init", "-q", root]);
	fs.writeFileSync(path.join(root, "f"), "x\n");

	const s = stub();
	gitStatus(s.pi);
	await s.fire("session_start", {}, { cwd: root, ui: { setStatus: (_k: string, v?: string) => s.status.push(v) } });
	check("git-status marks a dirty tree", (s.status.at(-1) ?? "").includes("✱"));

	const outside = stub();
	gitStatus(outside.pi);
	await outside.fire("session_start", {}, { cwd: tmpdir(), ui: { setStatus: (_k: string, v?: string) => outside.status.push(v) } });
	check("git-status is silent outside a repo", outside.status.length === 0);
}

if (failures.length > 0) {
	console.log(`${failures.length} check(s) failed`);
	process.exit(1);
}
console.log("all extension checks passed");
