#!/bin/sh
# Drives Slow Light in one iPhone simulator. See SKILL.md.
#   SIMULATOR_UDID=<udid> .claude/skills/verify/drive.sh build | doctor | launch [app argument ...] | shot NAME | files | test CLASS[/METHOD] ... | clean
set -eu
cd "$(dirname "$0")/../../.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
udid=${SIMULATOR_UDID:?name one iPhone simulator, from: xcrun simctl list devices available}
id=net.aieat.slowlight
app=build/dd/Build/Products/Debug-iphonesimulator/SlowLight.app
evidence=build/evidence
booted=build/evidence/.booted-$udid
mkdir -p "$evidence"

run_xcodebuild(){
	xcodebuild "$@" -project SlowLight.xcodeproj -scheme SlowLight -destination "platform=iOS Simulator,id=$udid" -derivedDataPath build/dd
}
boot(){
	xcrun simctl list devices booted | grep -q "$udid" && return
	xcrun simctl bootstatus "$udid" -b > /dev/null
	touch "$booted"
}

command=${1:-}
[ $# -eq 0 ] || shift
case $command in
build)
	run_xcodebuild build-for-testing > "$evidence/build.log" 2>&1 || { grep "error:" "$evidence/build.log" | sort -u; exit 1; }
	echo "Built $app";;
doctor)
	bad=0
	check(){ if [ -n "$2" ]; then echo "ok      $1: $2"; else echo "MISSING $1: $3"; bad=1; fi; }
	check "simulator" "$(xcrun simctl list devices booted | sed -n "/$udid/s/^ *//p")" "not booted, run launch"
	check "build" "$(test -d "$app" && plutil -extract CFBundleIdentifier raw "$app/Info.plist")" "run build"
	check "build is newer than the source" "$(test -d "$app" && test -z "$(find SlowLight -newer "$app/SlowLight" -newer "$app/default.metallib" -type f ! -name .DS_Store | head -1)" && echo yes)" "run build"
	installed=$(xcrun simctl get_app_container "$udid" $id 2>/dev/null || true)
	check "installed app is this build" "$(test -n "$installed" && cmp -s "$installed/SlowLight" "$app/SlowLight" && cmp -s "$installed/default.metallib" "$app/default.metallib" && echo yes)" "run launch"
	check "process" "$(xcrun simctl spawn "$udid" launchctl list 2>/dev/null | sed -n "/UIKitApplication:$id/s/[[:space:]].*//p")" "not running, run launch"
	exit $bad;;
launch)
	test -d "$app" || { echo "Run build first"; exit 1; }
	boot
	xcrun simctl install "$udid" "$app"
	xcrun simctl launch --terminate-running-process "$udid" $id "$@";;
shot)
	xcrun simctl io "$udid" screenshot "$evidence/${1:?name}.png" 2> /dev/null
	echo "$evidence/$1.png";;
files)
	support="$(xcrun simctl get_app_container "$udid" $id data)/Library/Application Support"
	for folder in Clips Photos; do
		echo "$folder:"
		ls -l "$support/$folder" 2>/dev/null || echo "No folder"
	done;;
test)
	[ $# -gt 0 ] || { echo "test needs CLASS or CLASS/METHOD"; exit 2; }
	boot
	name=$(echo "$1" | tr / -)
	rm -rf "${evidence:?}/$name" "$evidence/$name.xcresult"
	for want in "$@"; do set -- "$@" "-only-testing:SlowLightUITests/$want"; shift; done
	status=0
	run_xcodebuild test-without-building -parallel-testing-enabled NO -resultBundlePath "$evidence/$name.xcresult" "$@" \
		> "$evidence/$name.log" 2>&1 || status=$?
	grep -E "^Test Case .*(passed|failed)|error: -" "$evidence/$name.log" || { echo "No test ran"; status=1; }
	xcrun xcresulttool export attachments --path "$evidence/$name.xcresult" --output-path "$evidence/$name" > /dev/null
	jq -r '.[].attachments[] | "\(.exportedFileName)\t\(.suggestedHumanReadableName | sub("_[0-9]+_[-0-9A-F]+"; ""))"' "$evidence/$name/manifest.json" \
		| while IFS="$(printf '\t')" read -r file nice; do mv "$evidence/$name/$file" "$evidence/$name/$nice"; done
	echo "Pictures: $evidence/$name"
	exit $status;;
clean)
	xcrun simctl terminate "$udid" $id 2>/dev/null || true
	if [ -f "$booted" ]; then xcrun simctl shutdown "$udid"; rm "$booted"; fi
	echo "Kept: $evidence";;
*) sed -n '2,3s/^# *//p' "$0"; exit 2;;
esac
