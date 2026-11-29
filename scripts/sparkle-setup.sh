#!/bin/zsh
# One-time auto-update setup.
#   scripts/sparkle-setup.sh <feed-url>
#   e.g. scripts/sparkle-setup.sh https://example.github.io/gitdesk/appcast.xml
#
# Creates (or reuses) Sparkle's EdDSA signing key in your login Keychain and writes the public key
# and feed URL into Support/GitDesk.xcconfig. Updates are signed with the private key by
# scripts/release.sh; apps only install updates signed with it.
set -euo pipefail
ROOT="${0:A:h:h}"
FEED="${1:-}"
[[ "$FEED" == https://* ]] || { print -u2 "usage: scripts/sparkle-setup.sh https://…/appcast.xml"; exit 1; }

cd "$ROOT"
swift package resolve >/dev/null
BIN="$ROOT/.build/artifacts/sparkle/Sparkle/bin"

"$BIN/generate_keys" >/dev/null # creates the key on first run, keeps it afterwards
KEY="$("$BIN/generate_keys" -p)"

# "//" starts a comment in xcconfig files; "$()" expands to nothing and keeps the URL intact.
ESCAPED="$(print -r -- "$FEED" | sed 's|//|/$()/|')"
sed -i '' -e "s|^SPARKLE_FEED_URL =.*|SPARKLE_FEED_URL = $ESCAPED|" \
          -e "s|^SPARKLE_PUBLIC_KEY =.*|SPARKLE_PUBLIC_KEY = $KEY|" Support/GitDesk.xcconfig

print "Auto-updates configured:"
grep -E "^SPARKLE_" Support/GitDesk.xcconfig
print ""
print "Back up the private key somewhere safe (never commit it):"
print "  $BIN/generate_keys -x ~/gitdesk-sparkle-private-key"
