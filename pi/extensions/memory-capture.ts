/**
 * Memory Capture Extension
 *
 * The memory protocol in APPEND_SYSTEM.md asks for a capture pass at the end of
 * a session. Claude Code enforces it with a Stop hook; pi's `agent_end` is not
 * final idle (`agent_settled` is), so this nudges once per session from there.
 *
 * Fires only when the session did substantive work — it edited or wrote a file,
 * or ran at least MEMORY_CAPTURE_MIN_TOOLS tool calls (default 12) — and only
 * when no add_memory tool was called. Read-only lookups and quick questions
 * stay quiet, and the once-per-session flag stops the nudge from looping
 * through the run it starts.
 */

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const MIN_TOOLS = Number(process.env.MEMORY_CAPTURE_MIN_TOOLS ?? 12);

const NUDGE = [
	"memory capture: follow the memory protocol in your instructions.",
	"Silently search to dedupe, then add_memory(agent_id=\"pi\") for durable facts only —",
	"decisions, preferences, project/people — in the tier the protocol names.",
	"Do NOT narrate the pass: emit ONE terse line and nothing else —",
	"`memory: saved N — <2-4 word gist>`, or `memory: nothing durable`.",
].join(" ");

export default function memoryCaptureExtension(pi: ExtensionAPI) {
	let mutations = 0;
	let toolCalls = 0;
	let memorised = false;
	let nudged = false;

	const reset = () => {
		mutations = 0;
		toolCalls = 0;
		memorised = false;
		nudged = false;
	};

	pi.on("session_start", async () => reset());

	pi.on("tool_result", async (event) => {
		toolCalls += 1;
		const name = String(event.toolName ?? "");
		if (name === "edit" || name === "write") mutations += 1;
		if (name.includes("add_memory")) memorised = true;
	});

	pi.on("agent_settled", async () => {
		if (memorised || nudged) return;
		if (mutations === 0 && toolCalls < MIN_TOOLS) return;
		nudged = true;
		try {
			pi.sendUserMessage(NUDGE);
		} catch {
			// A blocked send must not retry on the next settle and loop.
		}
	});
}
