/**
 * pin-last-prompt (per-pane)
 *
 * Keeps your most recent prompt pinned on screen.
 *
 *  1. A one-line widget above the editor (truncates to width).
 *  2. Mirrors the prompt to a PER-PANE file so a tmux status line can show the
 *     prompt of the pane you are actually looking at, instead of whichever pi
 *     pane submitted last:
 *
 *       ~/.pi/agent/last-prompts/<pane-id>.txt   e.g. last-prompts/0.txt
 *
 *     tmux status:
 *       set -g status-position top
 *       set -g status-interval 1
 *       set -g status-left-length 250
 *       set -g status-left "#[bg=#7fdbca,fg=#1e1f22,bold] #S #[default]#(~/.pi/bin/last-prompt.sh)"
 *
 * Toggle the widget at runtime with /pin. Requires /reload after editing.
 */

import { mkdirSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const WIDGET_KEY = "pin-last-prompt";
const AGENT_DIR = process.env.PI_CODING_AGENT_DIR ?? join(homedir(), ".pi", "agent");
const MIRROR_DIR = join(AGENT_DIR, "last-prompts");
/** Pane id from tmux, e.g. "%3" -> "3"; "default" when pi runs outside tmux. */
const PANE_KEY = (process.env.TMUX_PANE ?? "default").replace(/^%/, "");
const MIRROR_FILE = join(MIRROR_DIR, `${PANE_KEY}.txt`);
/** Points the status helper at this pane's session so it can map the visible
 *  transcript text back to the prompt that produced it. */
const SESSION_POINTER = join(MIRROR_DIR, `${PANE_KEY}.session`);
const MAX_FILE_CHARS = 200;

type AnyContext = {
	hasUI?: boolean;
	ui: {
		setWidget: (key: string, value: unknown, opts?: { placement?: "aboveEditor" | "belowEditor" }) => void;
		notify?: (message: string, level?: string) => void;
	};
	sessionManager?: {
		getBranch: () => Array<{ message?: { role?: string; content?: unknown } }>;
		getSessionFile?: () => string | undefined;
	};
};

let current = "";
let visible = true;

function oneLine(value: string): string {
	return value.replace(/\s+/gu, " ").trim();
}

function truncate(value: string, max: number): string {
	if (max <= 1) return "";
	return value.length <= max ? value : `${value.slice(0, max - 1)}…`;
}

/** Status-line safe: no tabs/newlines, no tmux style markers, no control chars. */
function statusSafe(value: string): string {
	return oneLine(value)
		.replace(/#\[/g, "")
		.replace(/#\{/g, "")
		.replace(/[\u0000-\u001f\u007f]/g, " ")
		.replace(/\s+/gu, " ")
		.trim();
}

function messageText(message: { content?: unknown } | undefined): string {
	const content = message?.content;
	if (typeof content === "string") return content;
	if (!Array.isArray(content)) return "";
	return content
		.filter((block): block is { type: string; text: string } => {
			const b = block as { type?: unknown; text?: unknown };
			return b?.type === "text" && typeof b.text === "string";
		})
		.map((block) => block.text)
		.join(" ");
}

function draw(ctx: AnyContext): void {
	if (!ctx.hasUI) return;
	if (!visible || !current) {
		ctx.ui.setWidget(WIDGET_KEY, undefined);
		return;
	}
	ctx.ui.setWidget(WIDGET_KEY, (_tui: unknown, theme: { fg: (color: string, text: string) => string }) => ({
		render: (width: number) => [
			`${theme.fg("dim", "▸ ")}${theme.fg("muted", truncate(oneLine(current), Math.max(8, width - 4)))}`,
		],
		invalidate: () => {},
	}));
}

function remember(text: string, ctx: AnyContext): void {
	current = text;
	try {
		mkdirSync(MIRROR_DIR, { recursive: true });
		writeFileSync(MIRROR_FILE, `${statusSafe(truncate(text, MAX_FILE_CHARS))}\n`, "utf8");
		const sessionFile = ctx.sessionManager?.getSessionFile?.();
		if (sessionFile) writeFileSync(SESSION_POINTER, `${sessionFile}\n`, "utf8");
	} catch {
		// Non-fatal: the widget still works without the tmux mirror.
	}
	draw(ctx);
}

function rebuildFromSession(ctx: AnyContext): void {
	let found = "";
	try {
		const branch = ctx.sessionManager?.getBranch() ?? [];
		for (let i = branch.length - 1; i >= 0; i--) {
			const entry = branch[i];
			if (entry?.message?.role !== "user") continue;
			const text = messageText(entry.message);
			const trimmed = text.trim();
			if (trimmed && !trimmed.startsWith("/")) {
				found = text;
				break;
			}
		}
	} catch {
		found = current;
	}
	if (found) remember(found, ctx);
	else {
		current = "";
		draw(ctx);
	}
}

export default function pinLastPromptExtension(pi: ExtensionAPI): void {
	pi.on("input", async (event: any, ctx: any) => {
		if (event?.source === "extension") return;
		const text = typeof event?.text === "string" ? event.text : "";
		const trimmed = text.trim();
		// Slash commands and empty submits are not prompts worth pinning.
		if (!trimmed || trimmed.startsWith("/")) return;
		remember(text, ctx);
	});

	pi.on("session_start", async (_event: any, ctx: any) => {
		rebuildFromSession(ctx as AnyContext);
	});

	pi.on("session_tree", async (_event: any, ctx: any) => {
		rebuildFromSession(ctx as AnyContext);
	});

	pi.registerCommand("pin", {
		description: "Toggle the pinned last-prompt widget",
		handler: async (_args: any, ctx: any) => {
			visible = !visible;
			draw(ctx as AnyContext);
			ctx.ui.notify?.(visible ? "Prompt pin on" : "Prompt pin off", "info");
		},
	});
}
