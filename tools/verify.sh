#!/bin/sh
# Unit and UI tests in the iOS Simulator. Fails on a failed test, and when either test target ran nothing.
# Uses any installed iPhone simulator, or the one you name:  SIMULATOR_UDID=<udid> sh tools/verify.sh
# The App Store pictures (StoreShots) are left to tools/store_shots.sh. The log and result bundle go to build/verify/.
set -eu
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
out=build/verify
rm -rf "$out"
mkdir -p "$out"

udid=${SIMULATOR_UDID:-}
if [ -z "$udid" ]; then
	# Ask xcodebuild, because simctl also lists simulators that this Xcode cannot use. Pro iPhones come first: they are
	# the ones the app is made for, and the newest runtime may hold only the iPhone Duo.
	xcodebuild -project SlowLight.xcodeproj -scheme SlowLight -showdestinations 2>/dev/null \
		| sed '/Destinations incompatible/,$d' \
		| sed -nE 's/.*platform:iOS Simulator,.* id:([0-9A-F-]+), OS:[^,]+, name:(iPhone.*[^ ]) *}$/\1 \2/p' > "$out/iphones.txt"
	udid=$({ grep ' Pro' "$out/iphones.txt" || cat "$out/iphones.txt"; } | sed -n '1s/ .*//p')
	test -n "$udid" || { echo "No iPhone simulator for this Xcode"; exit 1; }
	echo "Simulator: $(sed -n "s/^$udid //p" "$out/iphones.txt")"
fi

status=0
# caffeinate, because a Mac that sleeps in the middle of a test makes it time out. A failed test runs once more, because the
# UI tests depend on real time and GitHub's Macs are slow.
caffeinate -is xcodebuild test -project SlowLight.xcodeproj -scheme SlowLight -destination "platform=iOS Simulator,id=$udid" \
	-derivedDataPath build/dd -resultBundlePath "$out/tests.xcresult" -parallel-testing-enabled NO \
	-retry-tests-on-failure -test-iterations 2 \
	-skip-testing:SlowLightUITests/StoreShots > "$out/xcodebuild.log" 2>&1 || status=$?
# Also when the second try passed.
grep -E "error:|\*\* .* FAILED" "$out/xcodebuild.log" | sort -u | head -n 40 || true
if [ "$status" -ne 0 ]; then
	echo "xcodebuild failed ($status). Full log: $out/xcodebuild.log"
fi

# xcodebuild exits 0 when it finds no tests to run, so count them.
xcrun xcresulttool get test-results tests --path "$out/tests.xcresult" > "$out/tests.json" || { echo "No test results"; exit 1; }
for target in SlowLightTests SlowLightUITests; do
	count(){
		jq --arg target "$target" --arg result "$1" '[.. | objects | select((.nodeType // "" | endswith("test bundle")) and .name == $target)
			| .. | objects | select(.nodeType == "Test Case" and .result == $result)] | length' "$out/tests.json"
	}
	passed=$(count Passed)
	echo "$target: $passed passed, $(count Failed) failed, $(count Skipped) skipped"
	# The log has no "error:" line for some failures of Swift Testing.
	jq -r --arg target "$target" '.. | objects | select((.nodeType // "" | endswith("test bundle")) and .name == $target)
		| .. | objects | select(.nodeType == "Test Case" and .result == "Failed")
		| "FAILED \(.nodeIdentifier // .name)", (.. | objects | select(.nodeType == "Failure Message") | "  \(.name)")' "$out/tests.json"
	[ "$passed" -gt 0 ] || { echo "$target: FAILED, no test passed"; status=1; }
done
exit "$status"
