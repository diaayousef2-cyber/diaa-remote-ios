#!/bin/bash
# Pictures and a clip of the app in the simulator, talking to the demo car inside it.
set -euo pipefail
cd "$(dirname "$0")/.."
bundle=com.diaa.tool.remote.ipad
out="$PWD/build/screens"
mkdir -p "$out"
export SIMCTL_CHILD_DIAA_DEMO_DIR="$PWD/Tests/Vectors"

device() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
kind = sys.argv[1]
found = [d for r, l in sorted(json.load(sys.stdin)["devices"].items()) if "iOS" in r for d in l if d["name"].startswith(kind)]
pro = [d for d in found if "Pro" in d["name"]]
print((pro or found)[-1]["udid"])' "$1"
}

phone=$(device iPhone)
pad=$(device iPad)
# Both start while the app is built.
xcrun simctl boot "$phone" || true
xcrun simctl boot "$pad" || true
xcodebuild -quiet -project DiaaRemote.xcodeproj -scheme DiaaRemote -configuration Debug -destination "id=$phone" -derivedDataPath "$PWD/build/Simulator" CODE_SIGNING_ALLOWED=NO build
app="$PWD/build/Simulator/Build/Products/Debug-iphonesimulator/DiaaRemote.app"

start() { xcrun simctl launch --terminate-running-process "$1" "$bundle" -demo "${@:2}" >/dev/null; }

prepare() {
  xcrun simctl bootstatus "$1" -b >/dev/null
  xcrun simctl status_bar "$1" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 || true
  xcrun simctl install "$1" "$app"
  # The first start is slow and not worth a picture.
  start "$1"
  sleep 6
}

shoot() { # device name look arguments…
  xcrun simctl ui "$1" appearance "$3"
  start "$1" "${@:4}"
  sleep 3.5
  xcrun simctl io "$1" screenshot --type=jpeg "$out/$2-$3.jpg" >/dev/null
}

prepare "$phone"
xcrun simctl ui "$phone" appearance dark
xcrun simctl io "$phone" recordVideo --codec=h264 --force "$out/phone.mov" &
clip=$!
sleep 1
start "$phone"
sleep 9
kill -INT "$clip"
wait "$clip" || true
for page in home controls status live charging share trips automations logs settings scenes garage maintenance destination more; do shoot "$phone" "phone-$page" dark -page "$page"; done
for page in home controls status charging trips garage settings scenes share automations logs more; do shoot "$phone" "phone-$page" light -page "$page"; done
for page in home charging trips settings; do shoot "$phone" "phone-$page-bottom" dark -page "$page" -show bottom; done
shoot "$phone" phone-status-doors dark -page status -show "scroll:Doors & windows"
shoot "$phone" phone-status-climate dark -page status -show "scroll:Climate & air"
shoot "$phone" phone-status-trip light -page status -show "scroll:Battery & trip"
shoot "$phone" phone-controls-windows dark -page controls -show "scroll:Windows & doors"
shoot "$phone" phone-controls-search light -page controls -show search:temp
shoot "$phone" phone-controls-favorites dark -page controls -show favorites
shoot "$phone" phone-detail-speed dark -page status -show detail:speed
shoot "$phone" phone-detail-tyres light -page status -show detail:tyres
shoot "$phone" phone-connection light -show connection
shoot "$phone" phone-scene-editor dark -page scenes -show editor
# A car that wants attention, and one never seen before.
shoot "$phone" phone-busy-home dark -busy
shoot "$phone" phone-busy-status light -busy -page status
shoot "$phone" phone-busy-safety dark -busy -page status -show "scroll:Lights & safety"
shoot "$phone" phone-busy-climate light -busy -page status -show "scroll:Climate & air"
shoot "$phone" phone-new dark -new
shoot "$phone" phone-pair light -new -show pair:fingerprint
shoot "$phone" phone-pair-code dark -new -show pair:code
shoot "$phone" phone-ble-home dark -ble
shoot "$phone" phone-ble-garage dark -ble -page garage
shoot "$phone" phone-ble-more light -ble -page more
shoot "$phone" phone-ble-share dark -ble -page share

# The owner edits the panels on the car while they are looked at here: before, and after by itself.
xcrun simctl ui "$phone" appearance dark
for page in controls status; do
  start "$phone" -edit -page "$page"
  sleep 3.5
  xcrun simctl io "$phone" screenshot --type=jpeg "$out/phone-$page-edit-1.jpg" >/dev/null
  sleep 5
  xcrun simctl io "$phone" screenshot --type=jpeg "$out/phone-$page-edit-2.jpg" >/dev/null
done

prepare "$pad"
for page in home controls status charging trips settings garage; do shoot "$pad" "pad-$page" dark -page "$page"; done
for page in home status controls share scenes; do shoot "$pad" "pad-$page" light -page "$page"; done
shoot "$pad" pad-detail dark -page status -show detail:battery

# A crash leaves its report on the Mac.
cp ~/Library/Logs/DiagnosticReports/DiaaRemote* "$out/" 2>/dev/null || true
