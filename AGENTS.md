# AGENTS.md — dotfiles (tmux + Pi terminal setup)

Guidance for any AI agent helping a user install, fix, or extend this repository.
Read the whole file before editing; most of the non-obvious behaviour comes from
tmux/Pi quirks that are easy to "fix" in a way that breaks the setup.

## What this repo is

Symlink-managed dotfiles that reproduce one specific terminal experience:

1. a **3-line tmux status block** (info line + 2-row prompt band) pinned to the top,
2. the band shows the user prompt belonging to **whatever Pi turn is visible** in
   the pane (not just the newest prompt),
3. Pi's own user-prompt block is styled to **match the band exactly** (blue `#56a8f5`,
   ink `#0d1117`, bold),
4. a local Kokoro TTS with a **right-click menu: Speak / Reply** for the selection,
5. per-pane state, so two Pi panes never show each other's prompt.

## Layout

| Repo path | Installed at | Notes |
|---|---|---|
| `tmux/tmux.conf` | `~/.tmux.conf` | `status 3`, `status-format[1..2]`, `MouseDown3Pane` menu, copy-mode-vi |
| `pi/agent/settings.json` | `~/.pi/agent/settings.json` | theme, model, `packages` (pi-speak), tool defaults |
| `pi/agent/mcp.json` | `~/.pi/agent/mcp.json` | web-search MCP server |
| `pi/agent/themes/intellij-cool.json` | `~/.pi/agent/themes/` | `promptBand` / `promptBandInk` → `userMessageBg` / `userMessageText` |
| `pi/agent/extensions/pin-last-prompt.ts` | `~/.pi/agent/extensions/` | writes `last-prompts/<pane>.txt` + `<pane>.session` |
| `pi/bin/pi` | `~/.pi/bin/pi` | wrapper: re-applies the bold patch, logs failures |
| `pi/bin/pi-prompt-block.py` | `~/.pi/bin/` | status block renderer (capture → shingles → vote → turn) |
| `pi/bin/patch-user-message-bold.sh` | `~/.pi/bin/` | patches Pi's bundle so user prompts render bold |
| `pi/bin/last-prompt.sh` | `~/.pi/bin/` | plain fallback renderer (unused by the current status bar) |
| `tts/*` | `~/.pi/tts/` | Kokoro CLI (`say.mjs`) + selection helpers |
| `ghostty/config` | `~/.config/ghostty/config` | **copied**, because `bg-art` rewrites it with an absolute image path |
| `ghostty/backgrounds/kareen.png` | `~/.config/ghostty/backgrounds/` | window background source art (third-party, personal use) |
| `pi/bin/bg-art` | `~/.pi/bin/` | builds the dimmed, aspect-matched canvas + updates the Ghostty config |
| `fish/`, `layout*.txt`, `led1.txt` | — | inherited; **not deployed** by `install.sh` |

`install.sh` symlinks (or `--copy`), backs up replaced files to
`~/dotfiles-backup-<ts>/`, runs `npm ci` in `~/.pi/tts`, ensures
`export PATH="$HOME/.pi/bin:$PATH"` in `~/.zshrc`, applies the bold patch and
reloads tmux. `--uninstall` removes links created by it.

## Hard rules

- **Never commit** `~/.pi/agent/auth.json`, `sessions/`, `last-prompts/`,
  `node_modules/`, `*.bak`, or a patched copy of Pi's bundle. `.gitignore` covers
  these; keep it that way.
- **Never hardcode machine paths** in committed files. Scripts use
  `#!/usr/bin/env python3` and `$HOME`. (The old `~/.pi/agent/last-prompt.txt`
  approach and `/opt/homebrew/bin/python3` in the status format are both gone
  for this reason.)
- **Do not deploy `ghostty/config` or `fish/*`** automatically: they reference
  `/usr/local/bin/fish`, which may not exist on the target machine.
- Keep the repo usable on a fresh machine: every change must survive
  `git clone && ./install.sh` with no manual file editing.
- The setup must degrade gracefully: no match → last prompt; no session file →
  `<pane>.txt`; no files → `(no prompt yet)`.

## tmux quirks that caused real bugs

| Symptom | Cause | Correct approach |
|---|---|---|
| `can't find the pane: mouse_pane` | `display-menu -t` and `paste-buffer -t` do **not** expand formats | use `-t =`, pass `#{pane_id}` inside `run-shell` / `#()` |
| right-click menu never appears | `-t '#{mouse_pane}'` makes the whole command fail, so nothing is drawn | same as above; after editing, verify with `tmux list-keys -T root \| grep MouseDown3Pane` |
| block ends where the text ends (not full width) | status text is not padded | `pi-prompt-block.py` pads each row to `client_width - 1` (1-cell pad comes from the format string) |
| dark notch at the right edge | script padded to `width-2` while the format added 1 pad | keep `prefix(1) + script(width-1) = width` |
| formatting ignored inside `#()` | formats **are** expanded inside `#()` in the status line (verified) — but not in command targets | pass `#{pane_id} #{client_width}` into the helper |

Multi-line status is `set -g status 3` plus `status-format[1]` / `[2]`; leave
`status-format[0]` at tmux's default so session chip, window list and clock keep
working.

## Pi-side design

- `pin-last-prompt.ts` writes per pane (`$TMUX_PANE`, `%3` → `3.txt`):
  - `<pane>.txt` — the last submitted prompt (sanitised, ≤ 200 chars, no `#[`/`#{`)
  - `<pane>.session` — that pane's session JSONL path (`ctx.sessionManager.getSessionFile()`)
  - keeps a `▸ …` widget above the editor and a `/pin` toggle
- `pi-prompt-block.py <pane> <width> <row>`:
  1. `tmux capture-pane -p -t <pane>` — works for Pi's fullscreen alt-screen
  2. normalise to `[a-z0-9]`, dice the screen into 32-char shingles, stride 8
  3. every shingle **votes** for the turn whose corpus contains it (assistant text
     + that turn's tool output)
  4. the turn with the most votes wins; `< 2` votes → fall back to `<pane>.txt`
  5. suffix `[7/22]` when showing an older turn; cache by `sha1(screen+session mtime)`
  - debug: `PI_PROMPT_BLOCK_DEBUG=1 pi-prompt-block.py %0 134 1` → `/tmp/pi-prompt-block-0.debug.json`
- Pi has **no scroll event API** and **no per-message style API**; that is why the
  block reads the terminal and why bolding user prompts patches the bundle.

## The bold user-prompt patch

Pi themes only carry colors (verified against the theme schema) and
`registerMessageRenderer()` covers custom messages only. `patch-user-message-bold.sh`
inserts `"\x1b[1m"+` before `theme.fg("userMessageText", content)` in
`dist/bundle/chunks/*.js` of the **active release** (`install/current-version`).

- idempotent; `--check` (exit 0/1), `--revert`, `--quiet`
- `pi update` replaces the release → the `~/.pi/bin/pi` wrapper re-applies it at
  the next start and writes `~/.pi/agent/bold-patch.log` if the anchor string is gone
- a missing anchor is a **no-op**, never corruption; if upstream renames the
  expression, update the `old`/`new` strings in the script
- if the user ever wants plain prompts: `--revert` **and** drop `,bold` from both
  `status-format` rows (otherwise the two areas stop matching)

## TTS / selection menu

- `tts/say.mjs`: markdown cleanup → sentence chunks ≤ 400 chars → Kokoro-82M
  (q4 ONNX, cached in `~/.cache/huggingface`) → 16-bit WAV → `afplay`
- `tts/selection-text.sh`: **clipboard first** (`pbpaste`), tmux buffer as
  fallback — in fullscreen mode Pi copies its own selection straight to the
  clipboard, so the tmux buffer is usually stale
- `speak-selection.sh` / `reply-selection.sh`: log to `/tmp/pi-tts.log`; Reply
  loads the text into buffer `pi-reply` and pastes it with `-p` into the clicked pane
- Linux port: `pbpaste` → `xclip -o`, `afplay` → `paplay`

## Ghostty background gotchas

| Symptom | Cause | Fix |
|---|---|---|
| art invisible, only dark field | canvas aspect ≠ window aspect with `fit = cover` → the middle band is kept and the corners (where the art was placed) are cropped away | build the canvas at the window aspect; `bg-art` reads it from `tmux display -p '#{client_width} …'` |
| art invisible after regenerating | Ghostty caches the background texture **per path** | `bg-art` writes `terminal-bg-<epoch>.png` each run and prunes old files |
| art too faint to see | `--dim` too low on a bright source; the corner fade multiplies it down again | raise `--dim` (0.6–0.8 for bright art) |
| nothing changes at all | existing surface did not re-read the config | `Cmd+Shift+,` (`reload_config`) or open a new window |
| `bg-art` traceback | Pillow missing for the active interpreter | `python3 -m pip install --user pillow` or `brew install pillow` |
| — | `--off` / `--on` / `--toggle` / `--reset` exist for turning the art off (workplace, screen sharing) | every one of them rewrites the Ghostty config, so a `Cmd+Shift+,` reload is needed |

Ghostty's own constraint: the background image is per-terminal (fine for tmux, since
one terminal hosts the whole session) and `background-image-fit = cover` requires a
matching aspect. Reloading is always a manual keypress — there is no CLI action runner.

## How to verify a change (do this, don't guess)

The user's live session must not be disturbed. Two harnesses exist:

```bash
# 1. render the status block of a throwaway session (pyte terminal emulator)
/tmp/cap-status.py 120 18 2.5            # needs pyte; prints rows 0-4
PROBE_PROMPT="text" /tmp/cap-status.py   # also shows a prompt in the block
CHECK_CELLS=1 ...                        # prints bg/fg/bold per cell

# 2. check what tmux actually sends to the terminal
tmux capture-pane -p -e -t %0 | grep -o $'\x1b\[1m[^\x1b]*' | head

# 3. sanity-check helpers directly
~/.pi/bin/pi-prompt-block.py %0 134 1 | cat -A | tail -1   # exactly width-1 chars
~/.pi/bin/patch-user-message-bold.sh --check; echo $?
```

Before declaring success: block fills the width on both rows, no dark notch,
empty state prints `(no prompt yet)`, and `pi --version` still runs.

## Common tasks

| Task | Do |
|---|---|
| change band colors | `vars.promptBand` / `promptBandInk` in the theme **and** both `status-format` rows |
| change wrapping/length | `usable` and truncation in `pi-prompt-block.py::render`, cap in the extension |
| add a prompt row | `set -g status 4` + `status-format[3]` with row `3` |
| new machine | `git clone … ~/dotfiles && ./install.sh`, then `pi auth login`, restart pi |
| after `pi update` | nothing — the wrapper patches; verify with `--check` if prompts look thin |
