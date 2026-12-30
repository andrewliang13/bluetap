#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/BlueTapTests.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
flags=(-O -whole-module-optimization -parse-as-library -swift-version 5 -target arm64-apple-macos15.2 -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$scratch/modules}")
# Each check is independent, so build and run them side by side.
check() {
    local name=$1; shift
    swiftc "${flags[@]}" "$@" "Tests/$name.swift" -o "$scratch/$name" && "$scratch/$name"
}
vision=(Sources/{ButtonSelection,ButtonVision,ClickGate,FrameScanner}.swift)
names=(Typecheck AccessChecks ApprovalChecks GateChecks VisionChecks FrameChecks)
swiftc "${flags[@]}" -typecheck Sources/*.swift >"$scratch/Typecheck.log" 2>&1 & pids=($!)
check AccessChecks Sources/AccessibilityMonitor.swift >"$scratch/AccessChecks.log" 2>&1 & pids+=($!)
check ApprovalChecks Sources/{ButtonSelection,ApprovalRules}.swift >"$scratch/ApprovalChecks.log" 2>&1 & pids+=($!)
for name in GateChecks VisionChecks FrameChecks; do
    check "$name" "${vision[@]}" >"$scratch/$name.log" 2>&1 & pids+=($!)
done
failed=0
for i in "${!names[@]}"; do
    wait "${pids[$i]}" || { echo "FAILED ${names[$i]}" >&2; failed=1; }
    cat "$scratch/${names[$i]}.log"
done
[[ $failed == 0 ]] || exit 1
if grep -nE 'postToPid|CGWarpMouseCursorPosition|CGAssociateMouseAndMouseCursorPosition|CGDisplayMoveCursorToPoint|mouseEvent\(|CGEvent\(|\.post\(tap:' Sources/*.swift; then
    echo 'Unexpected pointer event or cursor control in production sources' >&2
    exit 1
fi
echo 'Passed cursor API check.'
