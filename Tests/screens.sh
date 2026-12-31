#!/bin/bash
# Pictures of every page on one simulator (iPhone or iPad), and on the iPhone a clip. The app is launched
# once and moved from state to state by itself (App/UI/Tour.swift): a launch costs ten times a picture here.
set -uo pipefail
cd "$(dirname "$0")/.."
kind=${1:-iPhone}
bundle=com.diaa.tool.remote.ipad
out="$PWD/build/screens"
talk="$PWD/build/talk"
mkdir -p "$out" "$talk"
export SIMCTL_CHILD_DIAA_DEMO_DIR="$PWD/Tests/Vectors" SIMCTL_CHILD_DIAA_SHOTS="$talk"

xcodebuild -quiet -project DiaaRemote.xcodeproj -scheme DiaaRemote -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath "$PWD/build/Simulator" CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build || exit 1
app="$PWD/build/Simulator/Build/Products/Debug-iphonesimulator/DiaaRemote.app"
device=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
kind = sys.argv[1]
found = [d for r, l in sorted(json.load(sys.stdin)["devices"].items()) if "iOS" in r for d in l if d["name"].startswith(kind)]
# The size most people hold; fewer pixels are also drawn sooner.
want = r"iPhone \d+e?$" if kind == "iPhone" else r"iPad Air 11|iPad \("
best = [d for d in found if re.match(want, d["name"])] or found
print(best[-1]["udid"], best[-1]["name"])' "$kind")
echo "On $device"
device=${device%% *}
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device" -b >/dev/null
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 || true
xcrun simctl install "$device" "$app"

launch() {
  unlink "$talk/next" 2>/dev/null
  xcrun simctl launch --terminate-running-process "$device" "$bundle" -demo >/dev/null
}

go() { # a line of the tour; fails after 25 s
  unlink "$talk/ready" 2>/dev/null
  printf '%s' "$1" >"$talk/next.part"
  mv "$talk/next.part" "$talk/next"
  for _ in $(seq 250); do
    if [ -f "$talk/ready" ]; then
      echo "${1%%|*}: $(cat "$talk/ready")" >>"$out/tour.txt"
      return 0
    fi
    sleep 0.1
  done
  echo "No answer to: $1"
  return 1
}

# A commit may ask for some pictures only: a line "Pictures: <names as a regular expression>".
only=$(git log -1 --format=%B | sed -n 's/^Pictures: //p' | head -1)

launch
go "warm|dark|home||wait8" || launch
while IFS= read -r line <&3; do
  [ -z "$line" ] && continue
  name=${line%%|*}
  if [ -n "$only" ] && ! [[ $name =~ $only ]]; then continue; fi
  if ! go "$line"; then
    launch
    go "$line" || continue
  fi
  xcrun simctl io "$device" screenshot --type=jpeg "$out/$kind-$name.jpg" >/dev/null 2>&1
done 3< <(grep -v '^#' "Tests/screens-$kind.txt" | tr -d '\r')

if [ "$kind" = iPhone ] && [ -z "$only" ]; then
  go "clip|dark|home||busy"
  xcrun simctl io "$device" recordVideo --codec=h264 --force "$out/clip.mov" >/dev/null 2>&1 &
  clip=$!
  sleep 2
  for page in controls status charging trips home; do go "clip|=|$page||wait2"; done
  kill -INT "$clip"
  wait "$clip"
fi
# A crash leaves its report on the Mac.
cp ~/Library/Logs/DiagnosticReports/DiaaRemote* "$out/" 2>/dev/null
ls "$out" | wc -l
