#!/bin/zsh
# Development helper: launches the debug app on a repository and writes a PNG of its window.
#   scripts/snapshot.sh <repo> <out.png> [section] [file-suffix]
#   section: changes | history | history-all
set -euo pipefail
ROOT="${0:A:h:h}"
REPO="$1"; OUT="$2"; SECTION="${3:-changes}"; FILE="${4:-}"; BLAME="${GITDESK_BLAME:-}"
APP="${GITDESK_APP:-$ROOT/build/GitDesk.app}"

# Quit normally first: a killed app looks like a crash, and macOS then restores all its windows.
if pgrep -x GitDesk >/dev/null; then
  osascript -e 'with timeout of 5 seconds' -e 'tell application "GitDesk" to quit' -e 'end timeout' 2>/dev/null || true
fi
for _ in {1..25}; do pgrep -x GitDesk >/dev/null || break; sleep 0.2; done
pkill -9 -x GitDesk 2>/dev/null || true
rm -rf "$HOME/Library/Saved Application State/dev.gitdesk.GitDesk.savedState"
rm -f "$OUT"

open --env GITDESK_SNAPSHOT="$OUT" --env GITDESK_SECTION="$SECTION" --env GITDESK_FILE="$FILE" --env GITDESK_BLAME="$BLAME" -a "$APP" "$REPO"
for _ in {1..40}; do [[ -f "$OUT" ]] && break; sleep 0.25; done
[[ -f "$OUT" ]] && echo "$OUT" || { echo "no snapshot written" >&2; exit 1; }
