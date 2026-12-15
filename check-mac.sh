#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
python3 Tests/host.py
plutil -lint Info.plist
xcodebuild -project DiaaRemote.xcodeproj -scheme DiaaRemote -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$PWD/build/DerivedData" CODE_SIGNING_ALLOWED=NO build
if [[ "${DIAA_CHECK_SIMULATOR:-0}" == 1 ]]; then
  xcodebuild -project DiaaRemote.xcodeproj -scheme DiaaRemote -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath "$PWD/build/DerivedData" CODE_SIGNING_ALLOWED=NO build
fi
