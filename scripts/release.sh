#!/bin/zsh
# Signed, notarized release for distribution outside the Mac App Store (Developer ID).
#
# One-time setup:
#   1. A "Developer ID Application" certificate in your keychain
#      (Xcode ▸ Settings ▸ Accounts ▸ Manage Certificates ▸ + ▸ Developer ID Application;
#       only the team's Account Holder can create it).
#   2. Your team ID in Support/GitDesk.xcconfig (DEVELOPMENT_TEAM = …), or pass TEAM_ID=….
#   3. Notary credentials stored in the keychain:
#        xcrun notarytool store-credentials gitdesk-notary --apple-id <apple-id> --team-id <TEAM_ID>
#      (use an app-specific password from account.apple.com).
#
#   4. Optional, auto-updates: scripts/sparkle-setup.sh <feed-url> (once).
#
# Usage: scripts/release.sh             → build/release/GitDesk-<version>.dmg (notarized, stapled)
#                                          + build/updates/appcast.xml when auto-updates are set up
#        scripts/release.sh --publish   → also creates the GitHub release v<version> with both files
#                                          (needs the gh CLI and GITHUB_REPOSITORY in the xcconfig)
set -euo pipefail
ROOT="${0:A:h:h}"
cd "$ROOT"

setting() { grep -E "^$1 *=" Support/GitDesk.xcconfig | sed -E 's/^[^=]*= *//' | sed 's/\$()//g'; }
TEAM_ID="${TEAM_ID:-$(setting DEVELOPMENT_TEAM)}"
VERSION="$(setting MARKETING_VERSION)"
PROFILE="${NOTARY_PROFILE:-gitdesk-notary}"
GITHUB_REPOSITORY="$(setting GITHUB_REPOSITORY)"
PUBLISH=false
[[ "${1:-}" == "--publish" ]] && PUBLISH=true
IDENTITY="Developer ID Application"
OUT="$ROOT/build/release"

fail() { print -u2 "error: $1"; exit 1; }
[[ -n "$TEAM_ID" ]] || fail "No team ID. Set DEVELOPMENT_TEAM in Support/GitDesk.xcconfig or run with TEAM_ID=…"
security find-identity -v -p codesigning | grep -q "$IDENTITY" \
  || fail "No \"$IDENTITY\" certificate in the keychain. Create one in Xcode ▸ Settings ▸ Accounts ▸ Manage Certificates."
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 \
  || fail "No notary credentials named \"$PROFILE\". Run: xcrun notarytool store-credentials $PROFILE --apple-id <apple-id> --team-id $TEAM_ID"

rm -rf "$OUT"
mkdir -p "$OUT"

print "→ Archiving $VERSION"
xcodebuild -project GitDesk.xcodeproj -scheme "GitDesk App" -configuration Release \
  -archivePath "$OUT/GitDesk.xcarchive" -derivedDataPath "$OUT/DerivedData" \
  DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" \
  OTHER_CODE_SIGN_FLAGS="--timestamp" archive -quiet

print "→ Exporting with Developer ID"
cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>developer-id</string>
    <key>teamID</key><string>$TEAM_ID</string>
    <key>signingStyle</key><string>manual</string>
    <key>signingCertificate</key><string>$IDENTITY</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$OUT/GitDesk.xcarchive" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" -exportPath "$OUT/export" -quiet
APP="$OUT/export/GitDesk.app"
codesign --verify --deep --strict --verbose=2 "$APP"

print "→ Notarizing the app"
ditto -c -k --keepParent "$APP" "$OUT/GitDesk.zip"
xcrun notarytool submit "$OUT/GitDesk.zip" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"

print "→ Building and notarizing the disk image"
DMG="$OUT/GitDesk-$VERSION.dmg"
STAGING="$OUT/dmg"
mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "GitDesk $VERSION" -srcfolder "$STAGING" -ov -format UDZO "$DMG" >/dev/null
codesign --sign "$IDENTITY" --timestamp "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"

print "→ Checking Gatekeeper"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"

if [[ -n "$(setting SPARKLE_PUBLIC_KEY)" ]]; then
  print "→ Updating the Sparkle appcast"
  # Each GitHub release hosts its DMG; the feed URL points at the latest release's appcast.xml.
  DEFAULT_PREFIX="${GITHUB_REPOSITORY:+https://github.com/$GITHUB_REPOSITORY/releases/download/v$VERSION/}"
  PREFIX="${SPARKLE_DOWNLOAD_URL_PREFIX:-$DEFAULT_PREFIX}"
  [[ -n "$PREFIX" ]] || fail "Set GITHUB_REPOSITORY in the xcconfig or SPARKLE_DOWNLOAD_URL_PREFIX"
  # Kept between releases so the appcast lists every version (and delta updates can be generated).
  UPDATES="$ROOT/build/updates"
  mkdir -p "$UPDATES"
  cp "$DMG" "$UPDATES/"
  "$ROOT/.build/artifacts/sparkle/Sparkle/bin/generate_appcast" --download-url-prefix "$PREFIX" "$UPDATES"
  print "Upload $DMG to $PREFIX and $UPDATES/appcast.xml to $(setting SPARKLE_FEED_URL)"
fi

if $PUBLISH; then
  [[ -n "$GITHUB_REPOSITORY" ]] || fail "Set GITHUB_REPOSITORY in Support/GitDesk.xcconfig to publish"
  print "→ Publishing GitHub release v$VERSION on $GITHUB_REPOSITORY"
  ASSETS=("$DMG")
  if [[ -f "$ROOT/build/updates/appcast.xml" ]]; then
    ASSETS+=("$ROOT/build/updates/appcast.xml")
    # The appcast points every listed file (older DMGs, delta updates) at this release: upload them all.
    for name in $(grep -oE "releases/download/v$VERSION/[^\"]+" "$ROOT/build/updates/appcast.xml" | sed 's#.*/##' | sort -u); do
      [[ "$ROOT/build/updates/$name" == "$DMG" || "$name" == "${DMG:t}" ]] && continue
      [[ -f "$ROOT/build/updates/$name" ]] && ASSETS+=("$ROOT/build/updates/$name")
    done
  fi
  gh release create "v$VERSION" "${ASSETS[@]}" --repo "$GITHUB_REPOSITORY" \
    --title "GitDesk $VERSION" --generate-notes
fi
print "Done: $DMG"
