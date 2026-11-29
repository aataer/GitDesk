#!/bin/zsh
# Builds GitDesk.app from the Swift package (no Xcode project needed).
#   scripts/bundle.sh            → release build in build/GitDesk.app
#   scripts/bundle.sh debug      → debug build
#   scripts/bundle.sh release --open
# For signed, notarized releases use scripts/release.sh (Xcode project).
set -euo pipefail

CONFIG="${1:-release}"
ROOT="${0:A:h:h}"
APP="$ROOT/build/GitDesk.app"

cd "$ROOT"
swift build -c "$CONFIG" --product GitDesk
BIN="$(swift build -c "$CONFIG" --show-bin-path)/GitDesk"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/GitDesk"

# Info.plist: fill in the build variables from the shared xcconfig.
# Values from the xcconfig; "$()" is the xcconfig trick for writing "//" in URLs.
setting() { grep -E "^$1 *=" "$ROOT/Support/GitDesk.xcconfig" | sed -E 's/^[^=]*= *//' | sed 's/\$()//g'; }
sed -e "s/\$(EXECUTABLE_NAME)/GitDesk/" \
    -e "s/\$(PRODUCT_NAME)/GitDesk/" \
    -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$(setting PRODUCT_BUNDLE_IDENTIFIER)/" \
    -e "s/\$(MARKETING_VERSION)/$(setting MARKETING_VERSION)/" \
    -e "s/\$(CURRENT_PROJECT_VERSION)/$(setting CURRENT_PROJECT_VERSION)/" \
    -e "s/\$(MACOSX_DEPLOYMENT_TARGET)/$(setting MACOSX_DEPLOYMENT_TARGET)/" \
    -e "s|\$(SPARKLE_FEED_URL)|$(setting SPARKLE_FEED_URL)|" \
    -e "s|\$(SPARKLE_PUBLIC_KEY)|$(setting SPARKLE_PUBLIC_KEY)|" \
    "$ROOT/Support/Info.plist" > "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"

cp "$ROOT/Support/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Sparkle.framework (auto-updates) next to the executable's rpath.
mkdir -p "$APP/Contents/Frameworks"
ditto "$(swift build -c "$CONFIG" --show-bin-path)/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"

# Localizations: compile the String Catalog into <lang>.lproj folders.
xcrun xcstringstool compile "$ROOT/Support/Resources/Localizable.xcstrings" \
  --output-directory "$APP/Contents/Resources" >/dev/null
mkdir -p "$APP/Contents/Resources/en.lproj" # development language: keys are the English text

# Ad-hoc signature so the app launches locally.
codesign --force --deep --sign - --timestamp=none "$APP" >/dev/null

echo "Built $APP"
if [[ "${2:-}" == "--open" ]]; then open "$APP"; fi
