#!/bin/bash
# The host tests, then the device app as it is shipped (unsigned).
set -euo pipefail
cd "$(dirname "$0")"
python3 Tests/host.py
plutil -lint Info.plist
xcodebuild -quiet -project DiaaRemote.xcodeproj -scheme DiaaRemote -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$PWD/build/DerivedData" CODE_SIGNING_ALLOWED=NO build
