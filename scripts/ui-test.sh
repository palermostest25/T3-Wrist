#!/bin/sh
# Runs one scheme's UI tests in a simulator against tests/stub_server.py and exports screenshots.
#   scripts/ui-test.sh Wrist      "iPhone 17"
#   scripts/ui-test.sh WristWatch "Apple Watch SE 3 (40mm)"
set -eu
cd "$(dirname "$0")/.."
scheme=$1
device=$2
udid=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
found = [d["udid"] for os, ds in json.load(sys.stdin)["devices"].items() for d in ds if d["name"] == sys.argv[1]]
sys.exit(f"No simulator named {sys.argv[1]}") if not found else print(found[-1])' "$device")
case $scheme in Wrist) platform="iOS Simulator" ;; *) platform="watchOS Simulator" ;; esac
out="build/$(printf '%s-%s' "$scheme" "$device" | tr -c 'A-Za-z0-9\n' '-')"
rm -rf "$out"
mkdir -p "$out"

python3 tests/stub_server.py 8787 &
stub=$!
trap 'kill $stub' EXIT
xcrun simctl bootstatus "$udid" -b >/dev/null

status=0
xcodebuild test -project apps/Wrist.xcodeproj -scheme "$scheme" -destination "platform=$platform,id=$udid" \
    -derivedDataPath build/DerivedData -resultBundlePath "$out/result.xcresult" -parallel-testing-enabled NO \
    -skip-testing WristWatchUITests/WatchTests/testHandoffFromIPhone -skip-testing WristUITests/PhoneTests/testHandoffToWatch \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual -quiet || status=$?
xcrun xcresulttool export attachments --path "$out/result.xcresult" --output-path "$out/screenshots" || true
# Says which assertion failed. The quiet log only names the test.
xcrun xcresulttool get test-results summary --path "$out/result.xcresult" --compact |
    python3 -c 'import json, sys
for f in json.load(sys.stdin).get("testFailures", []): print("error:", f["testName"], f["failureText"])'
exit $status
