#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SIGN_IDENTITY:?Set your Developer ID Application identity}"
export PERSONAL=0
./build.sh
app=build/MenuMinimal.app
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$app" build/notarize.zip
asc notarization submit --file build/notarize.zip --wait --timeout 20m --output table
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose "$app"
mkdir -p website/public/download
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$app" website/public/download/MenuMinimal.zip
(cd website/public/download && shasum -a 256 MenuMinimal.zip > SHA256SUMS)
