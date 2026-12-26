#!/bin/sh
# Regenerates apps/Wrist.xcodeproj from apps/project.yml. Needs XcodeGen: brew install xcodegen
set -eu
cd "$(dirname "$0")/../apps"
xcodegen generate --spec project.yml
