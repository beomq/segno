#!/bin/bash
# Run TabTurn's PDF reader on macOS without importing scores into a library.
set -euo pipefail
if (( $# == 0 )); then
    echo "Usage: bash Training/benchmark/scan.sh path/to/*.pdf > readings.tsv" >&2
    exit 2
fi
here="$(cd "$(dirname "$0")" && pwd)"
app="$(cd "$here/../../TabTurn" && pwd)"
source_dir="${SCAN_SOURCE:-$app}"
model="${SCAN_MODEL:-$source_dir/RepeatSign.mlpackage}"
if [[ -f "$source_dir/Core/Score/ScoreScan.swift" ]]; then source_dir="$source_dir/Core/Score"; fi
work="$(mktemp -d "${TMPDIR:-/tmp/}tabturn-read.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/home" "$work/cache"
export HOME="$work/home" CFFIXED_USER_HOME="$work/home" TMPDIR="$work/cache/"
xcrun coremlcompiler generate "$model" "$work" --language Swift --swift-version 6.0 >&2
xcrun coremlcompiler compile "$model" "$work" >&2
# The app-only page renderer uses SavedScore and UIKit. Compile the original
# geometry and suggestedRows/played code up to that one method, or fail loudly.
awk '/^    static func pages\(_ score:/ { print "}"; done=1; exit } { print } END { if(!done) exit 1 }' \
    "$source_dir/PDFLayout.swift" > "$work/PDFLayout.swift"
order="$app/Core/Score/RepeatOrder.swift"
if [[ -f "$source_dir/RepeatOrder.swift" ]]; then order="$source_dir/RepeatOrder.swift"; fi
directions=(-D LEGACY_REPEAT_SCAN)
if [[ -f "$source_dir/PrintedDirections.swift" ]]; then directions=("$source_dir/PrintedDirections.swift"); fi
if [[ -f "$source_dir/SystemBreaks.swift" ]]; then directions+=(-D SYSTEM_BREAKS "$source_dir/SystemBreaks.swift"); fi
xcrun swiftc -O -module-cache-path "$work/modules" \
    "$app/Shared/Localization.swift" "$app"/Core/Score/{Score,ScoreSlice}.swift "$order" "${directions[@]}" "$source_dir/ScoreScan.swift" \
    "$work/PDFLayout.swift" "$work/RepeatSign.swift" "$here/main.swift" -o "$work/scan"
"$work/scan" "$@"
