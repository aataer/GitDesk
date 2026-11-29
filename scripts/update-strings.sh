#!/bin/zsh
# Extracts every localizable string from the sources into Support/Resources/Localizable.xcstrings
# (the same mechanism Xcode uses: swiftc -emit-localized-strings + xcstringstool sync).
# Existing translations are kept; new strings appear untranslated, removed ones are marked stale.
set -euo pipefail
ROOT="${0:A:h:h}"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

cd "$ROOT"
for target in GitCore GitDesk; do
  swift build --target "$target" \
    -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$OUT" >/dev/null
done
xcrun xcstringstool sync Support/Resources/Localizable.xcstrings --stringsdata "$OUT"/*.stringsdata
echo "Updated Support/Resources/Localizable.xcstrings ($(ls "$OUT" | wc -l | tr -d ' ') source files)"
