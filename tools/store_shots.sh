#!/bin/sh
# store_shots.sh [out_dir] [picture:size ...] : take the App Store pictures in Demo mode. With no list it takes all of them.
# The UI test class StoreShots attaches the pictures by name, with the lifetime .keepAlways. Each size gets a new
# simulator, deleted afterwards, so your own simulators and their data are never touched.
set -eu
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
out=${1:-store/app-store}
[ $# -eq 0 ] || shift
if [ $# -eq 0 ]; then
	for size in iphone-6.9 iphone-6.3; do
		for shot in 01-room 02-pulse 03-red-shift 04-things-to-try 05-delay-map 06-speed 07-recording; do set -- "$@" "$shot:$size"; done
	done
fi
for want in "$@"; do
	case $want in
	0[1-7]-*:iphone-6.9 | 0[1-7]-*:iphone-6.3) ;;
	*) echo "usage: store_shots.sh [out_dir] [picture:size ...], such as 02-pulse:iphone-6.9"; exit 2;;
	esac
done

work=build/store_shots udid=
rm -rf "$work"
mkdir -p "$work"
remove_simulator(){
	[ -n "$udid" ] || return 0
	xcrun simctl shutdown "$udid" 2>/dev/null || true
	xcrun simctl delete "$udid" || true
	udid=
}
trap remove_simulator EXIT
trap 'exit 130' INT TERM

# Prints "device-type runtime" for the newest iOS runtime with an iPhone whose main screen is exactly this many pixels.
simulator_type(){
	xcrun simctl list runtimes -j | jq -r '[.runtimes[] | select(.isAvailable and .platform == "iOS")]
		| sort_by(.version | split(".") | map(tonumber)) | reverse[] | .identifier as $runtime
		| .supportedDeviceTypes[] | select(.productFamily == "iPhone") | "\(.identifier) \($runtime) \(.bundlePath)"' > "$work/types.txt"
	while read -r type runtime bundle; do
		plist="$bundle/Contents/Resources/capabilities.plist"
		w=$(plutil -extract capabilities.ScreenDimensionsCapability.main-screen-width raw "$plist" 2>/dev/null) || continue
		h=$(plutil -extract capabilities.ScreenDimensionsCapability.main-screen-height raw "$plist" 2>/dev/null) || continue
		if [ "$w" = "$1" ] && [ "$h" = "$2" ]; then echo "$type $runtime"; return; fi
	done < "$work/types.txt"
}

bad=0
for size in iphone-6.9 iphone-6.3; do
	case " $* " in *":$size "*) ;; *) continue;; esac
	case $size in
	iphone-6.9) width=1320 height=2868;;
	iphone-6.3) width=1206 height=2622;;
	esac
	found=$(simulator_type "$width" "$height")
	test -n "$found" || { echo "FAILED $size: no installed iPhone simulator type is $width x $height"; bad=1; continue; }
	udid=$(xcrun simctl create "Slow Light $size" "${found% *}" "${found#* }")
	xcrun simctl bootstatus "$udid" -b > /dev/null
	xcrun simctl status_bar "$udid" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
		--cellularMode active --cellularBars 4 --operatorName '' --batteryState charged --batteryLevel 100
	caffeinate -is xcodebuild test -project SlowLight.xcodeproj -scheme SlowLight -destination "platform=iOS Simulator,id=$udid" \
		-derivedDataPath build/dd -resultBundlePath "$work/$size.xcresult" -parallel-testing-enabled NO \
		-only-testing:SlowLightUITests/StoreShots > "$work/$size.log" 2>&1 \
		|| { echo "FAILED $size: StoreShots did not pass, see $work/$size.log"; bad=1; }
	remove_simulator

	shots="$work/$size"
	xcrun xcresulttool export attachments --path "$work/$size.xcresult" --output-path "$shots" > /dev/null || { bad=1; continue; }
	for want in "$@"; do
		[ "${want#*:}" = "$size" ] || continue
		name=${want%%:*}
		# Xcode exports the attachment 01-room as 01-room_0_<UUID>.png.
		file=$(jq -r --arg name "${name}_" '[.[].attachments[] | select(.suggestedHumanReadableName | startswith($name))][0].exportedFileName // empty' "$shots/manifest.json")
		if [ -z "$file" ]; then echo "FAILED $want: no such picture in the test run"; bad=1; continue; fi
		got=$(sips -g pixelWidth -g pixelHeight "$shots/$file" | awk '/pixel/{printf "%s%s", sep, $2; sep="x"}')
		if [ "$got" != "${width}x$height" ]; then echo "FAILED $want: $got, not ${width}x$height"; bad=1; continue; fi
		mkdir -p "$out/screenshots/$size"
		sips -s format jpeg -s formatOptions 92 "$shots/$file" --out "$out/screenshots/$size/$name.jpg" > /dev/null
		echo "$out/screenshots/$size/$name.jpg"
	done
done
exit "$bad"
