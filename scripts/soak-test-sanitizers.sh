#!/bin/bash
# Exercise the XCTest host with synthetic peers. Never start the configured bot.
# A zero-minute window runs one complete pass (used by Actions).
set -euo pipefail
cd "$(dirname "$0")/.."

mode=${1-address}
minutes=${2-20}
if [[ $# -gt 2 || ! "$minutes" =~ ^[0-9]{1,4}$ || ! "$mode" =~ ^(address|thread)$ ]]; then
    echo "Usage: $0 [address|thread] [duration_minutes]" >&2
    exit 2
fi

case "$mode" in
    address)
        sanitizer=-enableAddressSanitizer
        export TEST_RUNNER_ASAN_OPTIONS=halt_on_error=1
        ;;
    thread)
        sanitizer=-enableThreadSanitizer
        export TEST_RUNNER_TSAN_OPTIONS=halt_on_error=1
        ;;
esac

logs="${SWIFTBOT_RESULTS:-$PWD/soak-logs}"
mkdir -p "$logs"
run=$(mktemp -d "$logs/$mode.XXXXXX")
echo "Sanitizer results: $run"
# File Provider can add FinderInfo to bundles under synced Documents,
# which breaks the XCTest host's code signing. Keep each checkout isolated.
checkout=$(pwd -P | shasum -a 256 | cut -c1-16)
derived="${RUNNER_TEMP:-$HOME/Library/Developer/Xcode/DerivedData}/SwiftBot-Soak-$checkout"
args=(-project SwiftBot.xcodeproj -scheme SwiftBot -configuration Debug
      -destination 'platform=macOS,arch=arm64' -parallel-testing-enabled NO
      -derivedDataPath "$derived/$mode"
      -onlyUsePackageVersionsFromResolvedFile "$sanitizer" YES)
if [[ "$mode" == thread ]]; then
    # Match the pinned libdave-swift TSan job. TSan cannot observe Swift's
    # custom serial executor handoff. Exercise that executor separately in CI.
    args+=('OTHER_SWIFT_FLAGS=$(inherited) -DDAVE_DEFAULT_ACTOR_EXECUTOR')
else
    # The instrumented, unoptimized HTML tree builder overflows a macOS
    # cooperative thread stack even on tiny fragments. Keep ASan enabled
    # while compiling just SwiftSoup with its shipping optimization level.
    args+=('SWIFTBOT_ASAN_OPT_SwiftSoup=-O'
           'SWIFT_OPTIMIZATION_LEVEL=$(SWIFTBOT_ASAN_OPT_$(PRODUCT_MODULE_NAME):default=$(inherited))')
fi
if [[ -n "${SWIFTBOT_PACKAGES:-}" ]]; then
    args+=(-clonedSourcePackagesDirPath "$SWIFTBOT_PACKAGES")
fi

# Time the test passes, excluding the first build. Never interrupt a running test.
xcodebuild "${args[@]}" build-for-testing 2>&1 | tee "$run/build.log"
deadline=$((SECONDS + 10#$minutes * 60))
pass=1
while :; do
    xcodebuild "${args[@]}" -resultBundlePath "$run/pass-$pass.xcresult" \
        test-without-building 2>&1 | tee "$run/pass-$pass.log"
    # XCTest can report a runtime issue as a warning and still exit successfully.
    if grep -Eq '(WARNING|ERROR|SUMMARY): (Address|Thread)Sanitizer:' "$run/pass-$pass.log"; then
        echo "Sanitizer finding in $run/pass-$pass.log" >&2
        exit 1
    fi
    if (( SECONDS >= deadline )); then break; fi
    pass=$((pass + 1))
done
