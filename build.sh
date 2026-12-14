#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
output="${1:-$PWD/build}"
mkdir -p "$output"
output=$(cd "$output" && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/BlueTap.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
app="$scratch/BlueTap.app"
helper="$app/Contents/Helpers/BlueTap Practice.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$helper/Contents/MacOS" "$scratch/AppIcon.iconset"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Practice/Info.plist "$helper/Contents/Info.plist"
identity="${BLUETAP_SIGN_IDENTITY:--}"
if [[ "$identity" == "-" ]]; then
    # Ad-hoc signatures change between releases. Distinguish the new grant
    # from a stale entry for an older executable with the same app name.
    version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
    plutil -replace CFBundleIdentifier -string "local.bluetap.desktop.v$version" "$app/Contents/Info.plist"
    plutil -replace CFBundleName -string "BlueTap $version" "$app/Contents/Info.plist"
    plutil -replace CFBundleDisplayName -string "BlueTap $version" "$app/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string "local.bluetap.practice.v$version" "$helper/Contents/Info.plist"
fi
swift -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$scratch/modules}" Resources/MakeIcon.swift "$scratch/AppIcon.iconset" "$app/Contents/Resources/AppIcon.icns"
flags=(-O -whole-module-optimization -parse-as-library -swift-version 5 -target arm64-apple-macos15.2 -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$scratch/modules}")
swiftc "${flags[@]}" Practice/Practice.swift -o "$helper/Contents/MacOS/Practice"
swiftc "${flags[@]}" Sources/*.swift -o "$app/Contents/MacOS/BlueTap"
plutil -lint "$app/Contents/Info.plist" "$helper/Contents/Info.plist"
xattr -cr "$app"
codesign --force --sign "$identity" --timestamp=none "$helper"
codesign --force --sign "$identity" --timestamp=none "$app"
codesign --verify --strict --deep --verbose "$app"
if [[ -e "$output/BlueTap.app" || -e "$output/BlueTap-macOS.zip" ]]; then
    echo "Use an empty output directory to keep your existing build." >&2
    exit 1
fi
ditto --norsrc --noextattr "$app" "$output/BlueTap.app"
# Finder can attach metadata when copying a bundle to a synced folder.
xattr -rd com.apple.FinderInfo "$output/BlueTap.app" 2>/dev/null || true
codesign --verify --strict --deep --verbose "$output/BlueTap.app"
ditto --norsrc --noextattr -c -k --keepParent "$app" "$output/BlueTap-macOS.zip"
echo "Ready at $output/BlueTap.app"
