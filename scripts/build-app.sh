#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Stops an update on an older Mac before it replaces the app that works there.
if (( $(sw_vers -productVersion | cut -d. -f1) < 26 )); then
    echo "tvBar requires macOS 26 or later." >&2
    exit 1
fi

read -ra archs <<< "${ARCHS:-$(uname -m)}"
identity="${SIGN_IDENTITY:--}"
app=build/tvBar.app

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers"

folders=()
for arch in "${archs[@]}"; do
    target=(--configuration release --triple "$arch-apple-macosx26.0")
    ./scripts/swiftpm.sh build "${target[@]}" --product tvBar
    ./scripts/swiftpm.sh build "${target[@]}" --product tvbar-cli
    folders+=("$(./scripts/swiftpm.sh build "${target[@]}" --show-bin-path)")
done

lipo -create "${folders[@]/%//tvBar}" -output "$app/Contents/MacOS/tvBar"
strip -Sx "$app/Contents/MacOS/tvBar"
lipo -create "${folders[@]/%//tvbar-cli}" -output "$app/Contents/Helpers/tvbar"
strip -Sx "$app/Contents/Helpers/tvbar"
chmod +x "$app/Contents/Helpers/tvbar"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace TVBarSourceFolder -string "$PWD" "$app/Contents/Info.plist"
plutil -replace TVBarSourceCommit -string "$(git rev-parse HEAD 2> /dev/null || true)" "$app/Contents/Info.plist"
if [[ -f Resources/AppIcon.icns ]]; then
    cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
fi

options=(--force --options runtime --sign "$identity")
if [[ "$identity" != "-" ]]; then
    options+=(--timestamp)
fi
codesign "${options[@]}" "$app/Contents/Helpers/tvbar"
codesign "${options[@]}" "$app"
codesign --verify --strict --deep "$app"
echo "Built $app ($(lipo -archs "$app/Contents/MacOS/tvBar"))"
