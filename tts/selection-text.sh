#!/bin/bash
# Print the most recent text selection.
#
# Two independent sources, because Pi's TUI mode decides where a selection ends up:
#   * Pi fullscreen mode captures the mouse -> Pi copies its selection straight to
#     the macOS clipboard (native pbcopy path), so tmux's paste buffer never updates.
#   * tmux copy-mode (regular mode) -> tmux paste buffer, and because
#     `set-clipboard on`, also the macOS clipboard.
# The clipboard is therefore the common denominator; the paste buffer is the fallback
# for terminals that do not support OSC 52.
set -o pipefail

clip="$(pbpaste 2>/dev/null || true)"
if [ -n "$(printf '%s' "$clip" | tr -d '[:space:]')" ]; then
  printf '%s' "$clip"
  exit 0
fi

buf="$(tmux save-buffer - 2>/dev/null || true)"
if [ -n "$(printf '%s' "$buf" | tr -d '[:space:]')" ]; then
  printf '%s' "$buf"
  exit 0
fi

exit 0
