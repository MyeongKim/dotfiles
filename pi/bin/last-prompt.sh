#!/bin/bash
# Render one row of the "last prompt" block in the tmux status bar.
#
#   last-prompt.sh <pane> <width> <row>
#     <pane>  = #{pane_id} of the active pane (e.g. "%3")
#     <width> = #{client_width} of the client being drawn
#     <row>   = 1 or 2 — the prompt is wrapped across the two block rows
#
# Layout per row: 3-cell prefix (supplied by status-format) + content + 1-cell
# right margin = #{client_width}. Content wraps on word boundaries and is
# truncated with "…" when it does not fit in two rows.
#
# Files are written by ~/.pi/agent/extensions/pin-last-prompt.ts:
#   ~/.pi/agent/last-prompts/<pane-id>.txt  (one line, already truncated)
dir="$HOME/.pi/agent/last-prompts"
pane="${1:-}"
width="${2:-120}"
row="${3:-1}"

file=""
[ -n "$pane" ] && file="$dir/${pane#%}.txt"
if [ ! -s "$file" ]; then
  file="$(/bin/ls -t "$dir"/*.txt 2>/dev/null | head -1)"
fi

text=""
if [ -n "$file" ] && [ -s "$file" ]; then
  text="$(head -n 1 "$file" | tr -d '\r')"
fi
[ -z "$text" ] && text="(no prompt yet)"

usable=$((width - 4))
[ "$usable" -lt 24 ] && usable=24

# Row 1 keeps whole words: cut at the last space that fits.
first=""
if [ "${#text}" -gt "$usable" ]; then
  first="${text:0:$usable}"
  case "$first" in
    *" "*) first="${first% *}" ;;
  esac
else
  first="$text"
fi

if [ "$row" = "1" ]; then
  out="$first"
else
  rest="${text:${#first}}"
  # drop the space(s) the wrap consumed
  while [ "${rest:0:1}" = " " ]; do rest="${rest:1}"; done
  out="${rest:0:$usable}"
  if [ "${#rest}" -gt "$usable" ]; then
    out="${out:0:$((usable - 1))}…"
  fi
fi

# Pad to the content width, then one cell of right margin.
pad=$((usable - ${#out}))
[ "$pad" -lt 0 ] && pad=0
printf '%s' "$out"
[ "$pad" -gt 0 ] && printf '%*s' "$pad" ''
printf ' '
