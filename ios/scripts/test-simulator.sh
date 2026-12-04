#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
device_id="${1:?Provide an iPad simulator UDID}"
# The runner is development tooling; keep only the real ZenOffice launcher after tests.
trap 'xcrun simctl uninstall "$device_id" com.genoffice.ipad.uitests.xctrunner >/dev/null 2>&1 || true' EXIT
xcodegen generate --spec project.yml
xcodebuild -project ZenOffice-iPad.xcodeproj -scheme ZenOffice-iPad \
  -destination "platform=iOS Simulator,id=$device_id" -derivedDataPath build CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- test
