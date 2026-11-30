# dotfiles — tmux + Pi terminal setup

Reproduces this terminal on any machine: a 3-line tmux status block that shows the
prompt associated with whatever is visible in the Pi transcript, a blue user-prompt
theme for Pi, per-pane prompt tracking, a local Kokoro TTS, and a right-click
Speak/Reply menu. Files live here and are **symlinked** into `$HOME`, so editing
either side is the same edit.

Agent/automation guidance lives in [`AGENTS.md`](AGENTS.md) — read it
before changing the status bar, the theme or the Pi patch.

## Install

```bash
git clone git@github.com:MyeongKim/dotfiles.git ~/dotfiles
cd ~/dotfiles && ./install.sh
pi auth login
# restart pi, then submit a prompt
```

`install.sh` symlinks everything (originals go to `~/dotfiles-backup-<ts>/`), runs
`npm ci` in `~/.pi/tts`, adds `~/.pi/bin` to `PATH`, applies the bold-prompt patch
and reloads tmux. `--copy` copies instead of linking, `--uninstall` removes links.

## Layout

| Repo path | Installs to | Purpose |
|---|---|---|
| `tmux/tmux.conf` | `~/.tmux.conf` | status-format block, `MouseDown3Pane` menu, copy-mode-vi |
| `pi/agent/settings.json` | `~/.pi/agent/settings.json` | theme, model, `packages`, tool defaults |
| `pi/agent/mcp.json` | `~/.pi/agent/mcp.json` | web-search MCP server |
| `pi/agent/themes/intellij-cool.json` | `~/.pi/agent/themes/` | blue user-prompt band (`#56a8f5` / `#0d1117`) |
| `pi/agent/extensions/pin-last-prompt.ts` | `~/.pi/agent/extensions/` | writes `<pane>.txt` + `<pane>.session` |
| `pi/bin/pi` | `~/.pi/bin/pi` | wrapper: keeps the bundle patch applied across `pi update` |
| `pi/bin/pi-prompt-block.py` | `~/.pi/bin/` | status block renderer (capture → shingle vote → turn) |
| `pi/bin/patch-user-message-bold.sh` | `~/.pi/bin/` | bold user prompts in Pi's TUI bundle |
| `pi/bin/last-prompt.sh` | `~/.pi/bin/` | plain last-prompt fallback |
| `tts/*` | `~/.pi/tts/` | Kokoro CLI (`say.mjs`) + selection helpers |
| `ghostty/config` | `~/.config/ghostty/config` | **copied, not linked** — `bg-art` rewrites it |
| `ghostty/backgrounds/kareen.png` | `~/.config/ghostty/backgrounds/` | source art for the window background |
| `pi/bin/bg-art` | `~/.pi/bin/` | builds the dimmed, aspect-matched background |
| `zsh/pi-bin.zsh` | — | the one PATH line, for reference |

## Inherited from the previous version of this repo

| Path | What it is | Deployed by `install.sh`? |
|---|---|---|
| `ghostty/config` | theme `Dark Pastel`, launches fish as the shell | no — that machine-specific shell path (`/usr/local/bin/fish`) is not valid everywhere |
| `fish/config.fish` | fish prompt/theme choices | no |
| `fish/fish_variables` | fish's own state file | no |
| `layout1.txt`, `led1.txt` | Kinesis keyboard layout / LED notes | no |

They are kept under version control as reference; `install.sh` only manages tmux, pi and tts.

## Never committed

`~/.pi/agent/auth.json` (API keys), `~/.pi/agent/sessions/`, `~/.pi/agent/last-prompts/`,
`node_modules/`, `*.bak`, and Pi's patched bundle (it is re-patched, not stored).

## Updating

```bash
cd ~/dotfiles && git pull        # then: tmux source-file ~/.tmux.conf
```

Because files are symlinked there is nothing to re-copy. After `pi update`, the
`pi` wrapper re-applies the bold patch on the next start; run
`~/.pi/bin/patch-user-message-bold.sh --check` if you want to verify.

## Window background art

`install.sh` copies the artwork, then runs:

```bash
~/.pi/bin/bg-art ~/.config/ghostty/backgrounds/kareen.png \
  --corner bottom-right --scale 0.66 --dim 0.62 --blur 1.4
```

Parameters live in `ghostty/background.conf` (currently `corner=bottom-right`,
`scale=0.85`, `dim=0.34`, `blur=1.6`), so `./install.sh` reproduces the same look.
It writes a dimmed canvas **matching the current tmux window aspect** and points
`~/.config/ghostty/config` at it. Press `Cmd+Shift+,` in Ghostty to reload (a new
filename is used each run so a stale texture is never served).

Toggle it (workplace / screen sharing):

```bash
bg-art --off      # plain dark background, no art
bg-art --on       # restore the art from ghostty/background.conf
bg-art --toggle   # flip between the two
bg-art --reset    # delete ~/.config/ghostty/config (Ghostty built-in defaults)
```

Each of these edits the Ghostty config, so press `Cmd+Shift+,` afterwards.

Requirements: `Pillow` (`python3 -m pip install --user pillow`, or `brew install pillow`).
The artwork is third-party fan art included for personal use — swap the file if you
redistribute this repo.

## Machine-specific notes

- tmux 3.2+ required (`display-menu`, multiline `status`).
- macOS: `afplay` + `pbpaste`. Linux: swap for `paplay` + `xclip -o` in `say.mjs`
  and `tts/selection-text.sh`.
- `pi-speak.json` is intentionally absent: it stores an absolute Kokoro model path
  and is regenerated on first use.
