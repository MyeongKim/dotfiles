#!/bin/bash
# Make Pi's user prompts bold in the TUI.
#
# Why this exists: Pi themes only carry colors (no bold token) and
# registerMessageRenderer() only covers custom messages, so the user-message
# renderer inside Pi's bundle is patched to emit a bold SGR before the text color.
#
# The patch targets the release that `install/current-version` points at, so it
# keeps working after `pi update` swaps releases — call it again after an update
# (the `pi` wrapper in ~/.pi/bin does that automatically).
#
#   patch-user-message-bold.sh          apply (idempotent)
#   patch-user-message-bold.sh --check  exit 0 when already patched, 1 otherwise
#   patch-user-message-bold.sh --revert undo
#   patch-user-message-bold.sh --quiet  no output unless something goes wrong
set -uo pipefail

MODE="apply"
QUIET=0
for arg in "$@"; do
  case "$arg" in
    --check) MODE="check" ;;
    --revert) MODE="revert" ;;
    --quiet) QUIET=1 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

say() { [ "$QUIET" -eq 1 ] || echo "$@"; }

INSTALL_ROOT="${PI_MANAGED_INSTALL_ROOT:-$HOME/.pi/agent/install}"

release_dir=""
if [ -r "$INSTALL_ROOT/current-version" ]; then
  version="$(cat "$INSTALL_ROOT/current-version")"
  [ -d "$INSTALL_ROOT/releases/$version" ] && release_dir="$INSTALL_ROOT/releases/$version"
fi
if [ -z "$release_dir" ]; then
  # fall back to the newest release on disk
  release_dir="$(ls -dt "$INSTALL_ROOT"/releases/*/ 2>/dev/null | head -1)"
  release_dir="${release_dir%/}"
fi

chunks_dir="$release_dir/node_modules/@earendil-works/pi-coding-agent/dist/bundle/chunks"
if [ ! -d "$chunks_dir" ]; then
  say "pi bundle not found (looked in $chunks_dir)" >&2
  [ "$MODE" = "check" ] && exit 1
  exit 1
fi

python3 - "$chunks_dir" "$MODE" "$QUIET" <<'PY'
import pathlib, sys

chunks_dir, mode, quiet = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3] == "1"
old = 'color:content=>theme.fg("userMessageText",content)'
new = 'color:content=>"\\x1b[1m"+theme.fg("userMessageText",content)'

patched, plain, touched = [], [], []
for path in sorted(chunks_dir.glob("*.js")):
    try:
        text = path.read_text()
    except OSError:
        continue
    if new in text:
        patched.append(path.name)
    elif old in text:
        plain.append(path.name)

if mode == "check":
    sys.exit(0 if patched and not plain else 1)

if not plain and not patched:
    print(f"no user-message renderer found in {chunks_dir}", file=sys.stderr)
    sys.exit(1)

src, dst = (old, new) if mode == "apply" else (new, old)
for name in patched if mode == "revert" else plain:
    path = chunks_dir / name
    text = path.read_text()
    if src in text:
        path.write_text(text.replace(src, dst))
        touched.append(name)

if not quiet:
    if touched:
        verb = "patched" if mode == "apply" else "reverted"
        print(f"{verb}: {', '.join(touched)} (release {chunks_dir.parents[2].name})")
        if mode == "apply":
            print("restart pi to see bold user prompts (the bundle loads at startup)")
    else:
        state = "already patched" if mode == "apply" else "already unpatched"
        print(f"{state}: {', '.join(patched or plain)}")
PY
