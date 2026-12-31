#!/bin/bash
# One step of a round on GitHub's Mac (scripts/bench.sh). Its files go to $OUT, one line about it to $OUT/summary.txt.
# Places 1 and 2, no simulator:
#   xcode                        versions
#   host                         host tests
#   check                        check-mac.sh: host tests and the device app; warnings.txt lists the compiler's warnings
#   debug                        the simulator app with the demo car, only built
#   ipa                          the unsigned IPA of this commit
# Places 3 and 4, with an iPhone and an iPad simulator:
#   pics iPhone|iPad|both [names]    pictures of the pages in Tests/screens-<device>.txt whose name fits the expression
#   clip iPhone|iPad                 a film from page to page
#   ui iPhone|iPad|both [Class[/test]]   the UI tests in Tests/UI
# Before any work: quiet, boot.
set -uo pipefail
cd "$(dirname "$0")/.."; root=$PWD; bundle=com.diaa.tool.remote.ipad; OUT=${OUT:?folder}; mkdir -p "$OUT" build
app="$root/build/Simulator/Build/Products/Debug-iphonesimulator/DiaaRemote.app"
stage() { printf '[%s UTC] %s\n' "$(date -u '+%H:%M:%S')" "$*"; }
summary() { echo "$*" > "$OUT/summary.txt"; }
# macOS has no timeout command. 142 is "ran out of time".
limit() { perl -e 'alarm shift; exec @ARGV or exit 127' "$@"; }
device() { cat "build/device-$1.txt"; }
devices() { case $1 in both) echo iPhone iPad;; iPhone|iPad) echo "$1";; *) echo "iPhone, iPad or both: $1" >&2; exit 2;; esac; }
warnings() { grep -E '(warning|error):' "$1" | sort -u > "$OUT/warnings.txt"; wc -l < "$OUT/warnings.txt" | tr -d ' '; }

# A fresh Mac and a fresh simulator are busy with themselves for minutes; what starts meanwhile never gets ready.
calm() { # name, longest wait in seconds
  local end=$((SECONDS + $2)) quiet=0
  while [ $SECONDS -lt $end ]; do
    stage "$1: load $(sysctl -n vm.loadavg), $(memory_pressure -Q | tail -1)"
    if [ "$(sysctl -n vm.loadavg | awk '{print int($2)}')" -lt 20 ]; then quiet=$((quiet + 1)); [ $quiet -ge 2 ] && return 0; else quiet=0; fi
    sleep 10
  done
  stage "$1: not calm after $2 seconds"
}
# The Mac's own apps and services take processor and memory from the simulator and the tests, and none is needed here.
# They are switched off for this login; what comes back or refuses is frozen. Only ever on GitHub's throwaway Mac.
# Before the simulator starts: it has processes with the same names. Left alone: Finder, Dock, the window server, logs,
# crash reports, networking, signing, and everything of Xcode.
quiet() { # folder for its log
  [ "${GITHUB_ACTIONS:-}" = true ] || return 0
  local out=$1 me name left waiting=; me=$(id -u); mkdir -p "$out"
  ps -Aro %cpu=,rss=,comm= | sed 's|/.*/||' | sort -k2 -rn | head -60 > "$out/mac-before.txt"
  for name in News Stocks Weather Tips Photos Music TV Podcasts Books Mail Messages FaceTime Calendar Reminders Notes Maps Home Freeform Shortcuts Siri "App Store" "System Settings" Safari "Google Chrome" "Microsoft Edge" Firefox OneDrive; do pkill -x "$name"; done
  # Services of the system for the person at the Mac: photos, mail, cloud, Siri, suggestions, news, games, updates, widgets.
  local names='photoanalysisd|mediaanalysisd|photolibraryd|cloudphotod|cloudd|bird|assistantd|assistant_service|siriactionsd|siriinferenced|siriknowledged|sirittsd|corespeechd|suggestd|knowledge-agent|knowledgeconstructiond|spotlightknowledged|corespotlightd|parsecd|parsec-fbf|duetexpertd|contextstored|triald|newsd|weatherd|stocksd|tipsd|gamed|homed|remindd|calaccessd|CalendarAgent|maild|icloudmailagent|imagent|callservicesd|identityservicesd|passd|walletd|financed|healthd|fitcored|amsengagementd|amsaccountsd|AMPLibraryAgent|AMPDevicesAgent|promotedcontentd|adprivacyd|ScreenTimeAgent|UsageTrackingAgent|familycircled|findmylocateagent|searchpartyuseragent|routined|sharingd|rapportd|chronod|NotificationCenter|ControlCenter|WallpaperAgent|softwareupdated|SoftwareUpdateNotificationManager|appstoreagent|appstored|mdworker_shared|mds_stores|BiomeAgent|biomesyncd|proactived|intelligenceplatformd|modelcatalogd|generativeexperiencesd|translationd|textunderstandingd'
  launchctl list | awk 'NR>1{print $3}' | grep -E '^com[.]apple[.]' | grep -Ei "($names|photo|siri|news|weather|stocks|tips|gamed|homed|remind|calendar|icloud|cloudd|suggest|knowledge|parsec|triald|screentime|wallpaper|notificationcenter|controlcenter|chronod|amsengagement|promotedcontent|biome|spotlight)" \
    | grep -Eiv 'xcode|dt[.]|coresimulator|security|trust' | sort -u > "$out/mac-labels.txt"
  while read -r name; do ( limit 10 launchctl disable "gui/$me/$name"; limit 10 launchctl bootout "gui/$me/$name" ) </dev/null >> "$out/mac-off.txt" 2>&1 & waiting="$waiting $!"; done < "$out/mac-labels.txt"
  # Only these: a bare "wait" could wait for the log of this very script.
  [ -z "$waiting" ] || wait $waiting
  left=$(ps -Ao pid=,comm= | awk '{pid=$1; $1=""; sub(/.*\//,""); sub(/^ /,""); print pid, $0}' | grep -E "^[0-9]+ ($names)\$" | awk '{print $1}')
  for name in $left; do sudo -n kill -STOP "$name" 2>/dev/null && ps -o pid=,comm= -p "$name" >> "$out/mac-frozen.txt"; done
  ps -Aro %cpu=,rss=,comm= | sed 's|/.*/||' | sort -k2 -rn | head -60 > "$out/mac-after.txt"
  stage "Built-in apps and services: $(wc -l < "$out/mac-labels.txt" | tr -d ' ') switched off, $(cat "$out/mac-frozen.txt" 2>/dev/null | wc -l | tr -d ' ') frozen, $(memory_pressure -Q | tail -1)"
}
# A fresh iPad starts every widget of every app at once, about 30 of them: over 5 GB, on a Mac with 7. No picture needs
# them. Their host is frozen the moment it appears (ended, it would only be started again), and what it had begun is ended.
nowidgets() {
  [ "${GITHUB_ACTIONS:-}" = true ] || return 0
  nohup bash -c 'end=$((SECONDS + 21000)); while [ $SECONDS -lt $end ]; do
      for pid in $(pgrep -x chronod); do case "$(ps -o state= -p "$pid")" in T*) ;; *) kill -STOP "$pid" 2>/dev/null || sudo kill -STOP "$pid"; echo "$(date -u +%H:%M:%S) froze chronod $pid";; esac; done
      # Ads, mail, home, reminders, suggestions and knowledge indexing kept a Mac at a load of 500 for 20 minutes.
      for name in amsengagementd promotedcontentd maild icloudmailagent homed remindd suggestd spotlightknowledged spotlightknowledged.updater photoanalysisd BackgroundShortcutRunner \
                  siriactionsd siriinferenced calaccessd routined fitcored healthd gamed parsecd ImagePlaygroundPosterExtension PridePosterExtension PhotosPosterProvider WeatherPoster AegirPoster EmojiPosterExtension MercuryPosterExtension ExtragalacticPoster Unity2025Poster UnityPoster GradientPosterExtension CollectionsPoster ShortcutsTopHitsExtension MessagesActionExtension; do
        for pid in $(pgrep -f "/$name( |\$)"); do case "$(ps -o state=,command= -p "$pid")" in T*) ;; *simruntime*|*CoreSimulator*) kill -STOP "$pid" 2>/dev/null && echo "$(date -u +%H:%M:%S) froze $name $pid";; esac; done; done
      pkill -9 -f "simruntime/.*/PlugIns/.*[.]appex/" && echo "$(date -u +%H:%M:%S) ended widgets"
      sleep 1; done' > "$OUT/widgets.txt" 2>&1 &
}

pick() { # the simulator for iPhone or iPad: the size most people hold, on the newest system
  xcrun simctl list devices available -j | python3 -c '
import json, re, sys
kind = sys.argv[1]
found = [d for r, l in sorted(json.load(sys.stdin)["devices"].items()) if "iOS-27" in r for d in l if d["name"].startswith(kind)]
want = r"iPhone \d+e?$" if kind == "iPhone" else r"iPad Air 11|iPad \("
best = [d for d in found if re.match(want, d["name"])] or found
print(best[-1]["udid"], best[-1]["name"])' "$1"
}
start() { # iPhone|iPad
  limit 180 xcrun simctl boot "$(device "$1")" || stage "Boot request answered with an error; looking at the state"
  limit 900 xcrun simctl bootstatus "$(device "$1")" -b | tail -1 || return 1
  calm "$1" 600
  limit 60 xcrun simctl status_bar "$(device "$1")" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3
  limit 100 xcrun simctl io "$(device "$1")" screenshot --type=jpeg "$OUT/$1-empty.jpg"
}
restart() { stage "Restarting $1"; limit 60 xcrun simctl shutdown "$(device "$1")"; rm -f "build/installed-$1"; start "$1"; }

only() { # iPhone|iPad: the Mac has 3 cores, and two simulators keep all of them busy with themselves
  local other=iPad; [ "$1" = iPad ] && other=iPhone
  if xcrun simctl list devices booted | grep -q "$(device $other)"; then stage "Resting $other"; limit 90 xcrun simctl shutdown "$(device $other)"; fi
  xcrun simctl list devices booted | grep -q "$(device "$1")" || start "$1"
}

build() { # once for each version of the source; what was built before is kept
  [ "$(cat build/simulator-built 2>/dev/null)" != "$SOURCE" ] || return 0
  local began=$SECONDS status
  limit 2400 xcodebuild -quiet -project DiaaRemote.xcodeproj -scheme DiaaRemote -configuration Debug -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$root/build/Simulator" CODE_SIGNING_ALLOWED=NO ARCHS=arm64 build > "$OUT/build.txt" 2>&1; status=$?
  stage "Built in $((SECONDS - began)) s: $status, $(warnings "$OUT/build.txt") warnings"; pkill -f 'SWBBuildService|XCBBuildService'
  [ $status = 0 ] || { grep 'error:' "$OUT/build.txt" | sort -u | head -30; summary "build failed"; return 1; }
  echo "$SOURCE" > build/simulator-built
}
installed() { # iPhone|iPad
  [ "$(cat "build/installed-$1" 2>/dev/null)" != "$SOURCE" ] || return 0
  limit 240 xcrun simctl install "$(device "$1")" "$app" && echo "$SOURCE" > "build/installed-$1"
}
crashes() { find ~/Library/Logs/DiagnosticReports -name 'DiaaRemote*' -newer "$OUT/.began" -exec cp {} "$OUT/" \; 2>/dev/null; rm -f "$OUT/.began"; ls "$OUT" | grep -c '\.ips$'; }

# The app is launched once and moved from state to state by itself (App/UI/Tour.swift), as in Tests/screens.sh.
launch() {
  rm -f "$talk/next" "$talk/ready"
  SIMCTL_CHILD_DIAA_DEMO_DIR="$root/Tests/Vectors" SIMCTL_CHILD_DIAA_SHOTS="$talk" limit 120 xcrun simctl launch --terminate-running-process "$(device "$kind")" "$bundle" -demo >/dev/null
}
go() { # a line of the tour, seconds
  rm -f "$talk/ready"; printf '%s' "$1" > "$talk/next.part"; mv "$talk/next.part" "$talk/next"
  for _ in $(seq $((${2:-25} * 10))); do
    [ ! -f "$talk/ready" ] || { echo "$kind ${1%%|*}: $(cat "$talk/ready")" >> "$OUT/tour.txt"; return 0; }
    sleep 0.1
  done
  stage "$kind, no answer to: $1"; return 1
}
open_app() { # leaves the app open and answering
  talk="$root/build/talk-$kind"; mkdir -p "$talk"
  local warm='warm|dark|home||wait2'
  only "$kind"
  { installed "$kind" && launch && go "$warm" 60; } || { launch && go "$warm" 60; } || { restart "$kind" && installed "$kind" && launch && go "$warm" 90; }
}
close_app() { limit 30 xcrun simctl terminate "$(device "$kind")" "$bundle" 2>/dev/null; }

step=${1:?step}; read -r which more <<< "${2:-}"; touch "$OUT/.began"
case $step in
quiet) [ "${GITHUB_ACTIONS:-}" = true ] || exit 2; sudo mdutil -a -i off >/dev/null 2>&1; quiet "$OUT";;
boot)
  [ "${GITHUB_ACTIONS:-}" = true ] || { echo "Only on GitHub's Mac" >&2; exit 2; }
  exec > >(tee -a "$OUT/steps.txt") 2>&1
  sysctl -n hw.memsize hw.ncpu; sudo mdutil -a -i off >/dev/null 2>&1; quiet "$OUT"; calm Mac 300
  for kind in iPhone iPad; do found=$(pick "$kind") || exit 1; echo "$kind: $found"; echo "${found%% *}" > "build/device-$kind.txt"; done
  pkill -f 'froze chronod'; nowidgets
  for kind in iPhone iPad; do start "$kind" || exit 1; done
  ps -Aro %cpu=,rss=,comm= | sed 's|/.*/||' | sort -k2 -rn | head -60 > "$OUT/processes.txt";;
xcode)
  { sw_vers; xcodebuild -version; swift --version; xcodebuild -showsdks; } > "$OUT/log.txt" 2>&1; status=$?
  summary "$(xcodebuild -version | tr '\n' ' ')"; exit $status;;
host) limit 1500 python3 Tests/host.py > "$OUT/log.txt" 2>&1; status=$?; summary "$(tail -1 "$OUT/log.txt")"; exit $status;;
check)
  limit 3000 bash check-mac.sh > "$OUT/log.txt" 2>&1; status=$?; [ $status != 0 ] || echo "$SOURCE" > build/device-built
  summary "$(warnings "$OUT/log.txt") warnings; $(grep -iE 'checks|passed|failed' "$OUT/log.txt" | tail -1)"; exit $status;;
debug) build && summary "built, $(cat "$OUT/warnings.txt" | wc -l | tr -d ' ') warnings";;
ipa)
  if [ "$(cat build/device-built 2>/dev/null)" != "$SOURCE" ]; then
    limit 2400 xcodebuild -quiet -project DiaaRemote.xcodeproj -scheme DiaaRemote -configuration Release -destination 'generic/platform=iOS' \
      -derivedDataPath "$root/build/DerivedData" CODE_SIGNING_ALLOWED=NO build > "$OUT/log.txt" 2>&1 || { summary "build failed"; exit 1; }
    echo "$SOURCE" > build/device-built
  fi
  rm -rf build/package; mkdir -p build/package/Payload
  ditto build/DerivedData/Build/Products/Release-iphoneos/DiaaRemote.app build/package/Payload/DiaaRemote.app || exit 1
  version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' build/package/Payload/DiaaRemote.app/Info.plist) || exit 1
  file="DiaaRemote-$version-${SOURCE:0:7}-unsigned.ipa"
  ditto -c -k --keepParent build/package/Payload "$OUT/$file" && unzip -tq "$OUT/$file" >/dev/null || { summary "the IPA is damaged"; exit 1; }
  summary "$file, $(stat -f %z "$OUT/$file") bytes";;
pics)
  build || exit 1; taken=0; missing=0
  for kind in $(devices "$which"); do
    open_app || { stage "$kind does not answer"; missing=$((missing + 1)); continue; }
    while IFS= read -r line <&3; do
      name=${line%%|*}
      [ -n "$name" ] && { [ -z "$more" ] || [[ $name =~ $more ]]; } || continue
      if { go "$line" || { launch; go "$line"; }; } && limit 60 xcrun simctl io "$(device "$kind")" screenshot --type=jpeg "$OUT/$kind-$name.jpg" >/dev/null 2>&1
      then taken=$((taken + 1)); else missing=$((missing + 1)); echo "$kind $name" >> "$OUT/missing.txt"; fi
    done 3< <(grep -v '^#' "Tests/screens-$kind.txt" | tr -d '\r')
    close_app
  done
  fell=$(crashes); summary "$taken pictures, $missing missing, $fell crashes"; [ $taken -gt 0 ] && [ $missing = 0 ] && [ "$fell" = 0 ];;
clip)
  build || exit 1; kind=$(devices "$which"); case $kind in *\ *) echo "One device" >&2; exit 2;; esac
  open_app || { summary "$kind does not answer"; exit 1; }
  go "clip|dark|home||busy"
  # bash lets background commands ignore the interrupt that ends a recording: waiting for it never ended.
  perl -e '$SIG{INT}="DEFAULT"; exec @ARGV' xcrun simctl io "$(device "$kind")" recordVideo --codec=h264 --force "$OUT/$kind.mov" >/dev/null 2>&1 & film=$!
  sleep 2; for page in controls status charging trips home; do go "clip|=|$page||wait2"; done
  kill -INT $film; for _ in $(seq 20); do kill -0 $film 2>/dev/null || break; sleep 1; done; kill -9 $film 2>/dev/null
  close_app; fell=$(crashes); summary "$(stat -f %z "$OUT/$kind.mov") bytes, $fell crashes"; [ -s "$OUT/$kind.mov" ] && [ "$fell" = 0 ];;
ui)
  build || exit 1; ( cd Tests/UI && xcodegen generate --quiet ) || exit 1; bad=0; said=
  for kind in $(devices "$which"); do
    only "$kind"; installed "$kind" || { bad=1; said="$said$kind: not installed; "; continue; }
    # As "Paste from Other Apps: Allow" in the simulator's Settings; it cannot show the question itself.
    sqlite3 "$HOME/Library/Developer/CoreSimulator/Devices/$(device "$kind")/data/Library/TCC/TCC.db" \
      "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, flags) VALUES ('kTCCServicePasteboard', '$bundle', 0, 2, 2, 1, 0);" || stage "Pasting stays unallowed"
    result="$root/build/ui-$kind.xcresult"; log="$OUT/$kind.txt"
    for try in 1 2; do
      rm -rf "$result"
      TEST_RUNNER_DIAA_DEMO_DIR="$root/Tests/Vectors" limit 1800 xcodebuild test -project Tests/UI/DiaaRemoteUI.xcodeproj -scheme DiaaRemoteUI \
        -destination "platform=iOS Simulator,id=$(device "$kind")" -derivedDataPath "$root/build/UI" -resultBundlePath "$result" -parallel-testing-enabled NO \
        -collect-test-diagnostics never -test-timeouts-enabled YES -default-test-execution-time-allowance 300 ${more:+"-only-testing:DiaaRemoteUI/$more"} > "$log" 2>&1; status=$?
      # A run in which no test began says nothing about the app: once more, with a restarted simulator.
      if [ $status = 0 ] || grep -qE "Test Case .* started|error:.*[.]swift" "$log" || [ $try = 2 ]; then break; fi
      cp "$log" "$OUT/$kind-first.txt"; restart "$kind"; installed "$kind"
    done
    passed=$(grep -cE "Test Case .* passed" "$log"); [ $status = 0 ] && [ "$passed" -gt 0 ] || bad=1
    said="$said$kind: $passed passed, $(grep -cE "Test Case .* failed" "$log") failed; "
    limit 120 xcrun xcresulttool export attachments --path "$result" --output-path "$OUT/$kind" >/dev/null 2>&1
  done
  fell=$(crashes); summary "$said$fell crashes"; [ $bad = 0 ] && [ "$fell" = 0 ];;
*) echo "Unknown step: $step" >&2; summary "unknown step"; exit 2;;
esac
