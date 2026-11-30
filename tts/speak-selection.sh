#!/bin/bash
# Speak the most recent selection (clipboard first, tmux buffer fallback).
LOG=/tmp/pi-tts.log
{
  echo "[$(date '+%H:%M:%S')] speak: starting"
} >> "$LOG"

text="$("$HOME"/.pi/tts/selection-text.sh 2>>"$LOG")"
if [ -z "$(printf '%s' "$text" | tr -d '[:space:]')" ]; then
  echo "[$(date '+%H:%M:%S')] speak: no selection" >> "$LOG"
  exit 0
fi
echo "[$(date '+%H:%M:%S')] speak: ${#text} chars: $(printf '%s' "$text" | head -c 80)" >> "$LOG"

printf '%s' "$text" | node "$HOME"/.pi/tts/say.mjs 2>>"$LOG"
echo "[$(date '+%H:%M:%S')] speak: done rc=$?" >> "$LOG"
