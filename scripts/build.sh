#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${1:-release}"
if [[ "${3:-}" == "--universal" ]]; then
    swift build -c "$configuration" --arch arm64 --arch x86_64
    binary_dir="$(swift build -c "$configuration" --arch arm64 --arch x86_64 --show-bin-path)"
else
    swift build -c "$configuration"
    binary_dir="$(swift build -c "$configuration" --show-bin-path)"
fi
app="${2:-dist/GIFMaster.app}"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary_dir/GIFMaster" "$app/Contents/MacOS/GIFMaster"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
for localization in Resources/*.lproj; do
    ditto "$localization" "$app/Contents/Resources/$(basename "$localization")"
done
codesign --force --sign - "$app"
echo "$PWD/$app"
