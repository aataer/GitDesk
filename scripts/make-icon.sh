#!/bin/zsh
# Regenerates Support/AppIcon.icns and the Xcode asset catalog icon from scripts/make-icon.swift.
set -euo pipefail
ROOT="${0:A:h:h}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

swift "$ROOT/scripts/make-icon.swift" "$WORK/1024.png" >/dev/null
ICONSET="$WORK/AppIcon.iconset"
APPICONSET="$ROOT/Support/Resources/Assets.xcassets/AppIcon.appiconset"
mkdir -p "$ICONSET" "$APPICONSET"

images=""
for base in 16 32 128 256 512; do
  for scale in 1 2; do
    px=$((base * scale))
    if [[ $scale == 2 ]]; then suffix="@2x"; else suffix=""; fi
    name="icon_${base}x${base}${suffix}.png"
    sips -z $px $px "$WORK/1024.png" --out "$ICONSET/$name" >/dev/null
    cp "$ICONSET/$name" "$APPICONSET/$name"
    images+="    { \"filename\" : \"$name\", \"idiom\" : \"mac\", \"scale\" : \"${scale}x\", \"size\" : \"${base}x${base}\" },\n"
  done
done
iconutil -c icns "$ICONSET" -o "$ROOT/Support/AppIcon.icns"
printf '{\n  "images" : [\n%b  ],\n  "info" : { "author" : "xcode", "version" : 1 }\n}\n' "${images%,\\n}\n" \
  > "$APPICONSET/Contents.json"
printf '{\n  "info" : { "author" : "xcode", "version" : 1 }\n}\n' \
  > "$ROOT/Support/Resources/Assets.xcassets/Contents.json"
echo "Updated Support/AppIcon.icns and Assets.xcassets/AppIcon.appiconset"
