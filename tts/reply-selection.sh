#!/bin/bash
# Paste the most recent selection into the pi pane (bracketed paste, no submit).
# $1 = target pane id (%N) from the right-click event; empty -> current pane.
LOG=/tmp/pi-tts.log
target="${1:-}"

text="$(/Users/mj/.pi/tts/selection-text.sh 2>>"$LOG")"
if [ -z "$(printf '%s' "$text" | tr -d '[:space:]')" ]; then
  echo "[$(date '+%H:%M:%S')] reply: no selection" >> "$LOG"
  exit 0
fi

printf '%s' "$text" | tmux load-buffer -b pi-reply -
if [ -n "$target" ]; then
  tmux paste-buffer -p -b pi-reply -t "$target"
else
  tmux paste-buffer -p -b pi-reply
fi
echo "[$(date '+%H:%M:%S')] reply: ${#text} chars -> ${target:-current pane}" >> "$LOG"
