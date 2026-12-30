#!/bin/bash
set -euo pipefail
output="${1:?Specify a directory for the simulation app and its results.}"
mkdir -p "$output"
output=$(cd "$output" && pwd)
cd "$(dirname "$0")/.."
if [[ -e "$output/BlueTapSimulation.app" || -e "$output/BlueTapSimulation.txt" ]]; then
    echo "Use a new output directory to preserve earlier test results." >&2
    exit 1
fi
scratch=$(mktemp -d "${TMPDIR:-/tmp}/BlueTapSimulation.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
app="$scratch/BlueTapSimulation.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>BlueTapSimulation</string>
<key>CFBundleExecutable</key><string>BlueTapSimulation</string>
<key>CFBundleIdentifier</key><string>local.bluetap.simulation</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.2</string>
<key>LSUIElement</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
swiftc -D PRACTICE_SIMULATION -O -whole-module-optimization -parse-as-library -swift-version 5 \
    -target arm64-apple-macos15.2 -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$scratch/modules}" \
    Sources/ButtonSelection.swift Sources/ButtonVision.swift Sources/ClickGate.swift Sources/WindowPress.swift Sources/ApprovalRules.swift Sources/AutoApprover.swift \
    Sources/FrameScanner.swift Tests/VisionChecks.swift Tests/PracticeSimulation.swift -o "$app/Contents/MacOS/BlueTapSimulation"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose "$app"
ditto --norsrc --noextattr "$app" "$output/BlueTapSimulation.app"
echo "Ready at $output/BlueTapSimulation.app"
