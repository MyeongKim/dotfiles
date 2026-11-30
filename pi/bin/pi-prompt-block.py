#!/usr/bin/env python3
"""Render one row of the "last prompt" block in the tmux status bar.

    pi-prompt-block.py <pane> <width> <row>

What it shows: the user prompt whose assistant answer is currently at the *top*
of the visible pane, so scrolling the transcript changes the block. Falls back
to the pane's last submitted prompt when nothing matches.

How it works:
  1. `tmux capture-pane -p -t <pane>` gives the visible text (works in Pi's
     fullscreen alt-screen as well as tmux's own scrollback).
  2. The pane's session file (`<pane>.session`, written by the pin-last-prompt
     extension) is parsed into turns: (user prompt, assistant answer).
  3. Both texts are normalised to [a-z0-9] so markdown markers and line wrapping
     stop mattering. The capture is diced into overlapping shingles; the first
     shingle (highest on screen) that occurs in a turn's transcript picks that
     turn. Tool output counts as part of the turn, so a screen full of tool
     results still resolves to the right prompt.
  4. That turn's prompt is wrapped over two rows and padded to fill the block.
"""
import hashlib
import json
import os
import re
import subprocess
import sys

HOME = os.path.expanduser("~")
DIR = os.path.join(HOME, ".pi", "agent", "last-prompts")
SHINGLE = 32      # normalized chars per search window
STRIDE = 8        # hop between windows
MIN_VOTES = 2     # ignore accidental single-shingle hits (boilerplate, paths)
CACHE_VERSION = 5


def norm(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", text.lower())


def read_text(path: str) -> str:
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            return fh.read().strip()
    except OSError:
        return ""


def capture(pane: str) -> str:
    try:
        out = subprocess.run(
            ["tmux", "capture-pane", "-p", "-t", pane],
            capture_output=True, text=True, timeout=2,
        )
        return out.stdout
    except Exception:
        return ""


def message_parts(content) -> tuple[str, bool]:
    """Return (text, is_tool_result) for a message content field."""
    if isinstance(content, str):
        return content, False
    if not isinstance(content, list):
        return "", False
    texts, tool = [], False
    for block in content:
        if not isinstance(block, dict):
            continue
        kind = block.get("type")
        if kind == "text" and isinstance(block.get("text"), str):
            texts.append(block["text"])
        elif kind in ("tool_result", "tool_use"):
            tool = True
    return "\n".join(texts), tool


def parse_turns(session_path: str) -> list[dict]:
    turns: list[dict] = []
    try:
        with open(session_path, "r", encoding="utf-8", errors="replace") as fh:
            for line in fh:
                line = line.strip()
                if not line:
                    continue
                try:
                    entry = json.loads(line)
                except json.JSONDecodeError:
                    continue
                if entry.get("type") != "message":
                    continue
                msg = entry.get("message") or {}
                role = msg.get("role")
                text, is_tool = message_parts(msg.get("content"))
                if role == "user":
                    if is_tool:
                        # tool output belongs to the turn that requested it
                        if turns and text.strip():
                            turns[-1]["corpus"].append(text)
                        continue
                    if not text.strip():
                        continue
                    turns.append({"prompt": text.strip(), "answer": "", "corpus": []})
                elif role == "assistant":
                    if not turns or is_tool:
                        continue
                    turns[-1]["answer"] += "\n" + text
                    turns[-1]["corpus"].append(text)
    except OSError:
        return []
    return [t for t in turns if t["answer"].strip()]


def shingles(plain: str) -> list[str]:
    if len(plain) < SHINGLE:
        return [plain] if plain else []
    return [plain[i:i + SHINGLE] for i in range(0, len(plain) - SHINGLE + 1, STRIDE)]


def pick_prompt(pane: str, key: str) -> str:
    fallback = read_text(os.path.join(DIR, f"{key}.txt"))
    session_path = read_text(os.path.join(DIR, f"{key}.session"))
    if not session_path or not os.path.exists(session_path):
        return fallback

    screen = capture(pane)
    if not screen.strip():
        return fallback
    haystack = norm(screen)

    digest = hashlib.sha1(
        f"{CACHE_VERSION}|{haystack}|{os.path.getmtime(session_path):.0f}".encode()
    ).hexdigest()
    cache_path = f"/tmp/pi-prompt-block-{key}.json"
    try:
        with open(cache_path, "r", encoding="utf-8") as fh:
            cache = json.load(fh)
        if cache.get("digest") == digest:
            return cache.get("prompt") or fallback
    except (OSError, json.JSONDecodeError):
        pass

    turns = parse_turns(session_path)
    # one normalized blob per turn (assistant text + its tool output)
    blobs = []
    for turn in turns:
        blob = "\x00".join(norm(chunk) for chunk in [turn["answer"], *turn["corpus"]])
        blobs.append(blob)

    # Vote: the turn that owns most of the visible text wins. Accidental hits on
    # boilerplate only ever produce one vote, so they cannot hijack the block.
    votes: dict[int, int] = {}
    first_seen: dict[int, int] = {}
    for position, chunk in enumerate(shingles(haystack)):
        if len(chunk) < SHINGLE:
            continue
        for index, blob in enumerate(blobs):
            if chunk in blob:
                votes[index] = votes.get(index, 0) + 1
                first_seen.setdefault(index, position)
                break

    if os.environ.get("PI_PROMPT_BLOCK_DEBUG"):
        try:
            with open(f"/tmp/pi-prompt-block-{key}.debug.json", "w", encoding="utf-8") as fh:
                json.dump(
                    {
                        "screen_chars": len(haystack),
                        "votes": {str(i): v for i, v in votes.items()},
                        "first_seen": {str(i): v for i, v in first_seen.items()},
                        "prompts": {str(i): t["prompt"][:80] for i, t in enumerate(turns)},
                    },
                    fh,
                    indent=2,
                )
        except OSError:
            pass

    prompt = fallback
    matched = None
    if votes:
        best = max(votes.values())
        if best >= MIN_VOTES:
            candidates = [i for i, v in votes.items() if v == best]
            matched = min(candidates, key=lambda i: first_seen[i])
            prompt = turns[matched]["prompt"]

    # subtle hint that the block is following the scroll position, not the newest turn
    if matched is not None and matched < len(turns) - 1:
        prompt = f"{prompt}  [{matched + 1}/{len(turns)}]"

    try:
        with open(cache_path, "w", encoding="utf-8") as fh:
            json.dump({"digest": digest, "prompt": prompt}, fh)
    except OSError:
        pass
    return prompt or fallback


def render(text: str, width: int, row: int) -> str:
    # 1-cell left pad (supplied by the status format) + content to the last column,
    # mirroring how Pi renders a user message block.
    usable = max(width - 1, 24)
    if len(text) > usable:
        first = text[:usable]
        cut = first.rfind(" ")
        if cut > 0:
            first = first[:cut]
    else:
        first = text
    if row == 1:
        out = first
    else:
        rest = text[len(first):].lstrip(" ")
        out = rest[:usable]
        if len(rest) > usable:
            out = out[: usable - 1] + "…"
    pad = max(usable - len(out), 0)
    return out + " " * pad


def main() -> None:
    pane = sys.argv[1] if len(sys.argv) > 1 else "%0"
    width = int(sys.argv[2]) if len(sys.argv) > 2 else 120
    row = int(sys.argv[3]) if len(sys.argv) > 3 else 1
    key = pane.lstrip("%")

    text = pick_prompt(pane, key) or "(no prompt yet)"
    text = re.sub(r"\s+", " ", text).strip()
    sys.stdout.write(render(text, width, row))


if __name__ == "__main__":
    main()
