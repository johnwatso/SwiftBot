#!/bin/bash
# Keep the generator and lint baseline reproducible without changing the host.
set -euo pipefail
tools=$(mktemp -d "$RUNNER_TEMP/swiftbot-tools.XXXXXX")
cd "$tools"

fetch_zip() {
    curl --fail --silent --show-error --location --retry 3 "$1" -o tool.zip
    echo "$2  tool.zip" | shasum -a 256 -c -
    unzip -q tool.zip
}

fetch_zip https://github.com/yonaskolb/XcodeGen/releases/download/2.46.0/xcodegen.zip \
    4d9e34b62172d645eed6457cac13fc222569974098ef4ee9c3368bedf0196806
fetch_zip https://github.com/realm/SwiftLint/releases/download/0.63.2/portable_swiftlint.zip \
    c59a405c85f95b92ced677a500804e081596a4cae4a6a485af76065557d6ed29
"$tools/xcodegen/bin/xcodegen" version
"$tools/swiftlint" version
printf '%s\n' "$tools/xcodegen/bin" "$tools" >> "$GITHUB_PATH"
