#!/bin/sh
# Signs in on an iPhone simulator, then checks that its paired watch simulator receives the watch's
# own sign-in and loads threads with it.
set -eu
cd "$(dirname "$0")/.."
eval "$(xcrun simctl list pairs -j | python3 -c '
import json, sys
pairs = [p for p in json.load(sys.stdin)["pairs"].values() if "unavailable" not in p["state"]]
sys.exit("No paired simulators") if not pairs else print("watch=%s phone=%s" % (pairs[-1]["watch"]["udid"], pairs[-1]["phone"]["udid"]))')"
out=build/handoff
rm -rf "$out"
mkdir -p "$out"
python3 tests/stub_server.py 8787 &
stub=$!
trap 'kill $stub' EXIT
xcrun simctl bootstatus "$phone" -b >/dev/null
xcrun simctl bootstatus "$watch" -b >/dev/null
xcrun simctl list pairs

run() {
    status=0
    xcodebuild test -project apps/Wrist.xcodeproj -scheme "$1" -destination "platform=$2,id=$3" -only-testing "$4" \
        -derivedDataPath build/DerivedData -resultBundlePath "$out/$1.xcresult" -parallel-testing-enabled NO \
        CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual -quiet || status=$?
    xcrun xcresulttool export attachments --path "$out/$1.xcresult" --output-path "$out/screenshots/$1" || true
    scripts/test-failures.sh "$out/$1.xcresult"
    [ $status = 0 ] || exit $status
}
run Wrist "iOS Simulator" "$phone" WristUITests/PhoneTests/testHandoffToWatch
# XCTest closed the app. On a real iPhone the watch can wake it, a simulator needs it open.
xcrun simctl launch "$phone" "$(xcrun simctl listapps "$phone" | grep -oE '"[A-Za-z0-9.-]+\.wrist"' | head -1 | tr -d '"')"
run WristWatch "watchOS Simulator" "$watch" WristWatchUITests/WatchTests/testHandoffFromIPhone
