#!/bin/sh
# Prints the failed assertions in a result bundle. xcodebuild -quiet only names the tests.
xcrun xcresulttool get test-results summary --path "$1" --compact | python3 -c '
import json, sys
for failure in json.load(sys.stdin).get("testFailures", []):
    print("error:", failure["testName"], failure["failureText"])'
