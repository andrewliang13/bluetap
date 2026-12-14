#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/BlueTapTests.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
flags=(-O -whole-module-optimization -parse-as-library -swift-version 5 -target arm64-apple-macos15.2 -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$scratch/modules}")
swiftc "${flags[@]}" -typecheck Sources/*.swift
swiftc "${flags[@]}" Sources/AccessibilityMonitor.swift Tests/AccessChecks.swift -o "$scratch/AccessChecks"
"$scratch/AccessChecks"
for name in GateChecks VisionChecks FrameChecks; do
    swiftc "${flags[@]}" Sources/{ButtonSelection,ButtonVision,ClickGate,FrameScanner}.swift "Tests/$name.swift" -o "$scratch/$name"
    "$scratch/$name"
done
if grep -nE 'postToPid|CGWarpMouseCursorPosition|CGAssociateMouseAndMouseCursorPosition|CGDisplayMoveCursorToPoint|mouseEvent\(|CGEvent\(|\.post\(tap:' Sources/*.swift; then
    echo 'Unexpected pointer event or cursor control in production sources' >&2
    exit 1
fi
echo 'Passed cursor API check.'
