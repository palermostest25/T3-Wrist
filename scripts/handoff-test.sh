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

xcode() {
    action=$1 scheme=$2 platform=$3 id=$4
    shift 4
    xcodebuild "$action" -project apps/Wrist.xcodeproj -scheme "$scheme" -destination "platform=$platform,id=$id" -destination-timeout 180 \
        -derivedDataPath build/DerivedData CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual -quiet "$@"
}
check() {
    status=0
    xcode test-without-building "$1" "$2" "$3" -only-testing "$4" -resultBundlePath "$out/$1.xcresult" -parallel-testing-enabled NO || status=$?
    xcrun xcresulttool export attachments --path "$out/$1.xcresult" --output-path "$out/screenshots/$1" || true
    [ $status = 0 ] && return
    scripts/test-failures.sh "$out/$1.xcresult"
    for device in "$phone" "$watch"; do
        echo "--- WatchConnectivity on $device"
        xcrun simctl spawn "$device" log show --last 15m --style compact --info --debug \
            --predicate 'subsystem == "wrist" OR (process CONTAINS "Wrist" AND senderImagePath CONTAINS "WatchConnectivity")' | grep -v flush | tail -80
    done
    exit $status
}

xcrun simctl bootstatus "$phone" -b >/dev/null
xcode build-for-testing Wrist "iOS Simulator" "$phone"
check Wrist "iOS Simulator" "$phone" WristUITests/PhoneTests/testHandoffToWatch

# Only now: two simulators at once are too slow for the sign-in sheet on a CI machine.
xcrun simctl bootstatus "$watch" -b >/dev/null
xcode build-for-testing WristWatch "watchOS Simulator" "$watch"
# Each simulator only learns that the other has the app when it is installed while both are running.
products=build/DerivedData/Build/Products
xcrun simctl install "$phone" "$products/Debug-iphonesimulator/Wrist.app"
xcrun simctl install "$watch" "$products/Debug-iphonesimulator/Wrist.app/Watch/Wrist Watch App.app"
# XCTest closed the iPhone app. A real watch can wake it, a simulator needs it open.
xcrun simctl launch "$phone" "$(plutil -extract CFBundleIdentifier raw "$products/Debug-iphonesimulator/Wrist.app/Info.plist")"
check WristWatch "watchOS Simulator" "$watch" WristWatchUITests/WatchTests/testHandoffFromIPhone
