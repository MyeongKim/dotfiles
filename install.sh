#!/bin/bash
# Install this dotfiles repo into the current $HOME.
#
#   ./install.sh            symlink every file into place (repo is the source of truth)
#   ./install.sh --copy     copy instead of symlink
#   ./install.sh --uninstall remove the links this script created
#
# Existing files are moved to ~/dotfiles-backup-<timestamp>/ first.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="link"
case "${1:-}" in
  ""|--link) MODE="link" ;;
  --copy) MODE="copy" ;;
  --uninstall) MODE="uninstall" ;;
  --help|-h)
    sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
    exit 0 ;;
  *)
    echo "unknown option: $1 (try --help)" >&2
    exit 2 ;;
esac

BACKUP="$HOME/dotfiles-backup-$(date +%Y%m%d-%H%M%S)"
created=0

link_one() { # <repo path> <home path>
  local src="$REPO/$1" dest="$HOME/$2"
  [ -e "$src" ] || { echo "  missing in repo: $1"; return 0; }
  mkdir -p "$(dirname "$dest")"
  if [ "$MODE" = "uninstall" ]; then
    if [ -L "$dest" ] && [ "$(readlink "$dest")" = "$src" ]; then rm -f "$dest"; echo "  unlinked $2"; fi
    return 0
  fi
  if [ -e "$dest" ] && [ ! -L "$dest" ]; then
    mkdir -p "$(dirname "$BACKUP/$2")"
    mv "$dest" "$BACKUP/$2"
    echo "  backed up $2"
  fi
  rm -f "$dest"
  if [ "$MODE" = "copy" ]; then cp "$src" "$dest"; else ln -s "$src" "$dest"; fi
  echo "  $MODE $2"
  created=$((created + 1))
}

echo "== tmux =="
link_one tmux/tmux.conf ".tmux.conf"

echo "== pi config =="
link_one pi/agent/settings.json ".pi/agent/settings.json"
link_one pi/agent/mcp.json ".pi/agent/mcp.json"
for f in "$REPO"/pi/agent/themes/*.json; do
  [ -e "$f" ] && link_one "pi/agent/themes/$(basename "$f")" ".pi/agent/themes/$(basename "$f")"
done
for f in "$REPO"/pi/agent/extensions/*.ts; do
  [ -e "$f" ] && link_one "pi/agent/extensions/$(basename "$f")" ".pi/agent/extensions/$(basename "$f")"
done

echo "== pi helpers =="
for f in "$REPO"/pi/bin/*; do
  [ -e "$f" ] && link_one "pi/bin/$(basename "$f")" ".pi/bin/$(basename "$f")"
done

echo "== ghostty (copied, not linked: bg-art rewrites it) =="
if [ -f "$REPO/ghostty/config" ]; then
  mkdir -p "$HOME/.config/ghostty/backgrounds"
  if [ -f "$HOME/.config/ghostty/config" ] && [ ! -L "$HOME/.config/ghostty/config" ]; then
    mkdir -p "$BACKUP/.config/ghostty"; cp "$HOME/.config/ghostty/config" "$BACKUP/.config/ghostty/config"
  fi
  cp "$REPO/ghostty/config" "$HOME/.config/ghostty/config"
  echo "  copy .config/ghostty/config"
fi
if [ -f "$REPO/ghostty/backgrounds/kareen.png" ]; then
  cp "$REPO/ghostty/backgrounds/kareen.png" "$HOME/.config/ghostty/backgrounds/kareen.png"
  echo "  copy .config/ghostty/backgrounds/kareen.png"
fi

echo "== tts =="
for f in "$REPO"/tts/*; do
  [ -f "$f" ] && link_one "tts/$(basename "$f")" ".pi/tts/$(basename "$f")"
done

if [ "$MODE" = "uninstall" ]; then
  echo "removed $created link(s); backups (if any) live in $BACKUP"
  exit 0
fi

chmod +x "$HOME"/.pi/bin/* 2>/dev/null || true
chmod +x "$HOME"/.pi/tts/*.sh 2>/dev/null || true

echo "== tts dependencies =="
# Symlinked files resolve imports from the repo, so in link mode the deps must
# live next to the repo copy of say.mjs; in copy mode they belong to ~/.pi/tts.
if [ "$MODE" = "copy" ]; then TTS_DIR="$HOME/.pi/tts"; else TTS_DIR="$REPO/tts"; fi
if command -v npm >/dev/null 2>&1; then
  if [ -f "$TTS_DIR/package-lock.json" ]; then
    (cd "$TTS_DIR" && npm ci --silent --no-audit --no-fund)
  else
    (cd "$TTS_DIR" && npm install --silent --no-audit --no-fund)
  fi
  echo "  installed in ${TTS_DIR#$HOME/}"
else
  echo "  npm not found — run 'npm ci' in ${TTS_DIR#$HOME/} later"
fi

echo "== shell PATH (wrapper keeps the bold patch applied) =="
SNIPPET='export PATH="$HOME/.pi/bin:$PATH"'
if ! grep -qF "$SNIPPET" "$HOME/.zshrc" 2>/dev/null; then
  printf '\n# pi wrapper (keeps the bold user-prompt patch across pi update)\n%s\n' "$SNIPPET" >> "$HOME/.zshrc"
  echo "  added to ~/.zshrc (restart the shell)"
else
  echo "  already in ~/.zshrc"
fi

echo "== pi bundle patch (bold user prompts) =="
"$HOME/.pi/bin/patch-user-message-bold.sh" || echo "  skipped: install pi first, then re-run this script"

echo "== terminal background art =="
if ! python3 -c "import PIL" >/dev/null 2>&1; then
  echo "  Pillow missing — installing for the current user"
  python3 -m pip install --user --quiet pillow 2>/dev/null || echo "  failed: run 'python3 -m pip install --user pillow' or 'brew install pillow'"
fi
if [ -x "$HOME/.pi/bin/bg-art" ] && [ -f "$HOME/.config/ghostty/backgrounds/kareen.png" ]; then
  SCALE=0.66; DIM=0.62; BLUR=1.4; CORNER=bottom-right
  # shellcheck disable=SC1090
  [ -f "$REPO/ghostty/background.conf" ] && . "$REPO/ghostty/background.conf"
  "$HOME/.pi/bin/bg-art" "$HOME/.config/ghostty/backgrounds/kareen.png" \
    --corner "$CORNER" --scale "$SCALE" --dim "$DIM" --blur "$BLUR" \
    || echo "  skipped (PIL missing? pip install pillow)"
else
  echo "  skipped: bg-art or artwork missing"
fi

echo "== tmux reload =="
command -v tmux >/dev/null 2>&1 && { tmux source-file "$HOME/.tmux.conf" 2>/dev/null && echo "  reloaded" || echo "  no tmux server running"; }

cat <<'NEXT'

Done.
  1. pi auth login            (credentials are never stored in this repo)
  2. restart pi               (the bold patch loads at startup)
  3. pi installs the packages listed in settings.json on first start
NEXT
