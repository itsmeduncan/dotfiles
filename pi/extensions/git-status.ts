/**
 * Git Status Extension
 *
 * Pi's footer already carries the folder, session, model, context usage and
 * cost, and the built-in footer renders the branch. What it does not show is
 * whether the working tree has changes or how far it has drifted from upstream,
 * so this sets a small status entry next to the branch: `✱` for a dirty tree,
 * `↑n↓m` against the upstream, both when both apply.
 *
 * Refreshed after each turn, throttled, and only when the cwd is inside a git
 * repo. Takes no optional locks, so it cannot collide with an agent's commit.
 */

import { execFile } from "node:child_process";
import { promisify } from "node:util";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const run = promisify(execFile);
const THROTTLE_MS = 3000;
const STATUS_KEY = "git-state";

type State = { dirty: boolean; ahead: number; behind: number };

function parse(out: string): State {
	const state: State = { dirty: false, ahead: 0, behind: 0 };
	for (const line of out.split("\n")) {
		if (!line) continue;
		if (!line.startsWith("#")) {
			state.dirty = true;
			continue;
		}
		const ab = /^# branch\.ab \+(\d+) -(\d+)$/.exec(line);
		if (ab) {
			state.ahead = Number(ab[1]);
			state.behind = Number(ab[2]);
		}
	}
	return state;
}

function render(state: State): string | undefined {
	const parts: string[] = [];
	if (state.dirty) parts.push("✱");
	if (state.ahead > 0) parts.push(`↑${state.ahead}`);
	if (state.behind > 0) parts.push(`↓${state.behind}`);
	return parts.length ? parts.join(" ") : undefined;
}

export default function gitStatusExtension(pi: ExtensionAPI) {
	let last = 0;
	let rendered: string | undefined;

	async function refresh(cwd: string | undefined, setStatus: (value: string | undefined) => void) {
		if (!cwd) return;
		const now = Date.now();
		if (now - last < THROTTLE_MS) return;
		last = now;
		try {
			const { stdout } = await run("git", ["-C", cwd, "status", "--porcelain=v2", "--branch"], {
				timeout: 3000,
				env: { ...process.env, GIT_OPTIONAL_LOCKS: "0" },
			});
			const next = render(parse(stdout));
			if (next === rendered) return;
			rendered = next;
			setStatus(next);
		} catch {
			if (rendered !== undefined) {
				rendered = undefined;
				setStatus(undefined);
			}
		}
	}

	const schedule = (_event: unknown, ctx: { cwd: string; ui?: { setStatus?: (key: string, value?: string) => void } }) => {
		const setStatus = ctx.ui?.setStatus;
		if (!setStatus) return Promise.resolve();
		return refresh(ctx.cwd, (value) => setStatus(STATUS_KEY, value));
	};

	pi.on("session_start", schedule);
	pi.on("turn_end", schedule);
}
