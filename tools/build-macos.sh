#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
app="dist/macos/Awful Cases.app"
mkdir -p "$app/Contents/MacOS"
cp macos/Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
swiftc -target "$(uname -m)-apple-macosx14.0" -warnings-as-errors macos/CaseTransform.swift macos/LayoutCorrection.swift macos/CaseService.swift macos/Selection.swift macos/RichHTML.swift macos/ClipboardActions.swift macos/main.swift \
    -o "$app/Contents/MacOS/AwfulCases"
# Reuse the local identity across rebuilds so macOS can recognize the app.
# An explicit signing identity also supports other developers and CI.
identity="${AWFUL_CASES_SIGN_IDENTITY:-}"
if [ -z "$identity" ]; then
    if security find-identity -v -p codesigning | grep -F '"Awful Cases Local Signing"' >/dev/null; then
        identity="Awful Cases Local Signing"
    else
        identity="-"
    fi
fi
codesign --force --sign "$identity" "$app"
codesign -dr - "$app"
codesign --verify --strict "$app"
"$app/Contents/MacOS/AwfulCases" --self-check
printf 'Built: %s\n' "$app"
