#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=build/MenuMinimal.app
mkdir -p "$app/Contents/"{MacOS,Resources}
plutil -lint Resources/Info.plist
cp Resources/Info.plist "$app/Contents/"
cp Resources/MenuMinimal.icns "$app/Contents/Resources/"
args=()
if [[ "${PERSONAL:-0}" == 1 ]]; then args+=(-D PERSONAL); fi
swiftc -target arm64-apple-macos26.0 -O ${args[@]+"${args[@]}"} Sources/*.swift -o "$app/Contents/MacOS/MenuMinimal"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$app"
else
  codesign --force --sign - "$app"
fi
codesign --verify --strict --verbose "$app"
