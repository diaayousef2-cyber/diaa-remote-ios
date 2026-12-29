#!/bin/bash
# Keeps a Mac of GitHub ready for as long as there is work: gets one, tries it, and about an hour before it has to stop
# gets the next one in its other place and tries that too. One for each kind, each in the background:
#   bash scripts/bench-keep.sh tests   [run place]     places 1 and 2
#   bash scripts/bench-keep.sh screens [run place]     places 3 and 4
# run place: a Mac that already runs, taken over without a trial. The place in use is in build/bench/place-<kind>.txt.
# A Mac is never given back here: one that fails its trial is kept ("NEEDS A LOOK"), one that ended by itself is replaced.
# All ends with: touch build/bench/finished, then bench-send.sh end <place>.
set -uo pipefail
cd "$(dirname "$0")/.."; mkdir -p build/bench; repo=diaayousef2-cyber/diaa-remote-ios; use=${1:?tests or screens}; given=${2:-}
case $use in
tests) slot=${3:-1}; both=3; trial=(check);;
screens) slot=${3:-3}; both=7; trial=("pics both ^home-dark\$");;
*) echo "tests or screens" >&2; exit 2;;
esac
case $use$slot in tests[12]|screens[34]) ;; *) echo "Place $slot does not do $use" >&2; exit 2;; esac
rm -f build/bench/finished; export BENCH_KEEPER=1
say() { echo "[$(date '+%H:%M')] $use: $*"; }
state() { gh run view "$1" -R $repo --json status --jq .status 2>/dev/null; }
finished() { [ ! -e build/bench/finished ] || { say "finished"; exit 0; }; }
while :; do
  ready=
  for try in 1 2 3; do
    finished; adopted=$given; given=
    if [ -n "$adopted" ]; then id=$adopted; [ "$(state "$id")" = in_progress ] || { say "run $id is not running"; continue; }
    else
      log=build/bench/start-$slot.log; bash scripts/bench-send.sh start $slot > $log 2>&1; got=$?; finished; id=$(sed -n 's/^run //p' $log)
      [ $got = 0 ] || { say "place $slot, try $try: no Mac"; tail -2 $log; continue; }
    fi
    began=$(date -d "$(gh run view "$id" -R $repo --json jobs --jq '.jobs[0].startedAt')" +%s) || began=$(date +%s)
    say "place $slot: Mac of run $id, since $(date -d "@$began" '+%H:%M')"; ready=1
    [ -z "$adopted" ] || break
    # What this Mac can do is known before real work goes there; the trial also leaves the app built.
    name=trial-$(date '+%d-%H%M%S'); BENCH_SLOT=$slot BENCH_WAIT=5400 bash scripts/bench-send.sh "$name" "${trial[@]}" > build/bench/trial-$slot.log 2>&1 & sender=$!
    while kill -0 $sender 2>/dev/null; do
      sleep 15; finished; [ "$(state "$id")" != completed ] || { sleep 30; kill $sender 2>/dev/null; ready=; break; }
    done
    wait $sender; passed=$?
    [ -n "$ready" ] || { say "place $slot: the Mac of run $id ended by itself"; continue; }
    say "place $slot, trial: $(cat "build/bench/$name/steps.txt" 2>/dev/null || echo 'no answer')"
    [ $passed = 0 ] || say "place $slot: NEEDS A LOOK, build/bench/$name; the Mac is kept"
    break
  done
  [ -n "$ready" ] || { say "NO USABLE MAC"; exit 1; }
  echo $slot > build/bench/place-$use.txt; say "READY: place $slot, until about $(date -d "@$((began + 20400))" '+%H:%M')"
  ended=
  while [ "$(date +%s)" -lt $((began + 16800)) ]; do
    sleep 120; finished; [ "$(state "$id")" != completed ] || { ended=1; break; }
  done
  if [ -n "$ended" ]; then say "the Mac ended by itself: getting another in place $slot"; continue; fi
  slot=$((both - slot)); say "one hour left: getting the next Mac in place $slot"
done
