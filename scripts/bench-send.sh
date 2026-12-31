#!/bin/bash
# Sends the last commit and a list of steps to the test bench on GitHub's Mac (scripts/bench.sh) and waits for the results.
#   bash scripts/bench-send.sh <new name> "<step>" ["<step>" ...]   results in build/bench/<name>/; steps: scripts/bench-step.sh
#   bash scripts/bench-send.sh start <place>             gets a Mac for almost 6 hours; ends one that is there
#   bash scripts/bench-send.sh alive <place>             what the Mac does now (every 2 minutes)
#   bash scripts/bench-send.sh fetch <place> <folder>    the results so far
#   bash scripts/bench-send.sh end <place>               gives the Mac back. Always do this when the work is done.
# Places 1 and 2 take xcode, host, check and ipa; 3 and 4 pics, clip and ui. A round goes to the place its keeper named
# (build/bench/place-tests.txt, place-screens.txt) or to BENCH_SLOT. BENCH_WAIT: longest wait in seconds.
# What is sent is public: only committed files, and only after a look for personal data (build/private.txt, never committed).
set -uo pipefail
cd "$(dirname "$0")/.."; repo=diaayousef2-cyber/diaa-remote-ios; url=https://github.com/$repo.git; name=${1:?name}; shift; mkdir -p build/bench
place() { case ${1:-} in [1-4]) slot=$1; prefix=bench/$1;; *) echo "Which place, 1 to 4?" >&2; exit 2;; esac; }
private() { # text on stdin; fails when something personal is in it, and also when it cannot be looked for
  [ -s build/private.txt ] || { echo "build/private.txt is missing: nothing is sent unchecked" >&2; return 1; }
  local found; found=$(cut -c1-200000 | grep -oniE -e ".{0,20}($(cat build/private.txt)).{0,20}"); case $? in
  1) return 0;; 0) echo "STOP, personal data:" >&2; head -20 <<< "$found" >&2;; *) echo "The check for personal data failed" >&2;; esac; return 1
}
ship() { # branch, round, steps: a commit without history of the last commit's files; prints it
  local source index blob tree commit; source=$(git rev-parse HEAD) || return 1
  { git diff origin/v2 "$source" | grep -E '^\+'; printf '%s\n' "$@"; } | private || return 1
  index="$(git rev-parse --absolute-git-dir)/bench-index.$$"; blob=$(printf '%s\n' "$2" "$source" "${@:3}" | git hash-object -w --stdin) &&
  GIT_INDEX_FILE=$index git read-tree "$source" && GIT_INDEX_FILE=$index git update-index --add --cacheinfo "100644,$blob,bench-task.txt" &&
  tree=$(GIT_INDEX_FILE=$index git write-tree); local made=$?; rm -f "$index"; [ $made = 0 ] || return 1
  commit=$(GIT_AUTHOR_NAME=bench GIT_AUTHOR_EMAIL=bench@localhost GIT_COMMITTER_NAME=bench GIT_COMMITTER_EMAIL=bench@localhost git commit-tree "$tree" -m "Bench: $2") &&
  git push -qf "$url" "$commit:refs/heads/$prefix/$1" >&2 || return 1
  echo "$commit"
}
case $name in
start) # Waits until there is a Mac; a request that found none within GitHub's 15 minutes is made again.
  place "${1:-}"; revision=$(ship start start) || exit 1; echo "sent $revision"; id=
  for _ in $(seq 24); do
    sleep 5; id=$(gh run list -R $repo -b "$prefix/start" -c "$revision" -L 1 --json databaseId --jq '.[0].databaseId // empty') || id=
    [ -z "$id" ] || break
  done
  [ -n "$id" ] || { echo "No run was found for $revision" >&2; exit 1; }; echo "run $id"; retries=0
  for _ in $(seq 240); do
    # Only for keepers: a wish by hand is a wish, whatever the file says.
    if [ -n "${BENCH_KEEPER:-}" ] && [ -e build/bench/finished ]; then gh run cancel "$id" -R $repo; echo "No longer needed"; exit 3; fi
    read -r state began <<< "$(gh run view "$id" -R $repo --json status,jobs --jq '.status+" "+(([.jobs[0].steps[]?|select(.name=="Set up job" and .status=="completed")]|length)|tostring)')"
    [ "${state:-}" = in_progress ] && [ "${began:-0}" -gt 0 ] && { echo "Place $slot has a Mac"; exit 0; }
    if [ "${state:-}" = completed ]; then
      if [ "${began:-0}" -gt 0 ] || [ $retries -ge 3 ]; then echo "The bench ended: run $id" >&2; exit 1; fi
      retries=$((retries + 1)); echo "No Mac, try $retries"; gh run rerun "$id" -R $repo || exit 1
    fi
    sleep 30
  done; echo "Still no Mac: run $id waits on" >&2; exit 1;;
alive) place "${1:-}"; git fetch -q --no-write-fetch-head --depth 1 "$url" "+$prefix/alive:refs/bench/alive$slot" && git show "refs/bench/alive$slot:alive.txt" || exit 1; echo "now: $(date -u)"; exit;;
fetch) place "${1:-}"; [ ! -e "${2:?folder}" ] || { echo "$2 exists already" >&2; exit 2; }
  git -c core.autocrlf=false clone -q --depth 1 -b "$prefix/results" "$url" "$2" && rm -rf "$2/.git" || exit 1
  cat "$2/steps.txt" "$2/done.txt" 2>/dev/null; exit 0;;
end) place "${1:-}"; ship next end; exit;;
esac

[[ $name =~ ^[A-Za-z0-9._-]+$ ]] || { echo "Letters, digits, dot, dash and underscore only: $name" >&2; exit 2; }
[ $# -gt 0 ] || { echo "No steps" >&2; exit 2; }
use=
for step in "$@"; do
  case $step in
  xcode|host|check|debug|ipa) kind=tests;;
  "pics iPhone"|"pics iPad"|"pics both"|"pics iPhone "*|"pics iPad "*|"pics both "*|"clip iPhone"|"clip iPad"|"ui iPhone"|"ui iPad"|"ui both"|"ui iPhone "*|"ui iPad "*|"ui both "*) kind=screens;;
  *) echo "Unknown step: $step" >&2; exit 2;;
  esac
  [ -z "$use" ] || [ $use = $kind ] || { echo "tests and screens are two Macs: send two rounds" >&2; exit 2; }
  use=$kind
done
place "${BENCH_SLOT:-$(cat "build/bench/place-$use.txt" 2>/dev/null)}"
case $use$slot in tests[12]|screens[34]) ;; *) echo "Place $slot does not do $use" >&2; exit 2;; esac
out=build/bench/$name; [ ! -e "$out" ] || { echo "$out exists already" >&2; exit 2; }
# One round at a time: a second one would replace the first before the Mac has seen it.
lock=build/bench/lock-$slot
until mkdir "$lock" 2>/dev/null; do
  holder=$(cat "$lock/pid" 2>/dev/null); if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then rm -rf "$lock"; continue; fi
  echo "Place $slot is busy with another round"; sleep 20
done
echo $$ > "$lock/pid"; trap 'rm -rf "$lock"' EXIT; trap 'exit 1' INT TERM
sent=$(ship next "$name" "$@") || exit 1; echo "sent $sent to place $slot, source $(git rev-parse --short HEAD)"
ref=refs/bench/results$slot; seen=; done=; end=$((SECONDS + ${BENCH_WAIT:-7200})); mkdir -p "$out"
while [ -z "$done" ] && [ $SECONDS -lt $end ]; do
  sleep 10; new=$(git ls-remote "$url" "refs/heads/$prefix/results" | cut -f1)
  [ -n "$new" ] && [ "$new" != "$seen" ] && git fetch -q --no-write-fetch-head --depth 1 "$url" "+$prefix/results:$ref" 2>/dev/null || continue
  seen=$(git rev-parse $ref); [ "$(git show $ref:commit.txt 2>/dev/null)" = "$sent" ] || continue
  # After every step: what is there can be looked at while the rest still runs.
  git -c core.autocrlf=false archive $ref | tar -x -C "$out"; [ ! -e "$out/done.txt" ] || done=1
done
cat "$out/steps.txt" 2>/dev/null
[ -n "$done" ] || { echo "Not finished in time; what came is in $out" >&2; exit 1; }
! grep -qvE '^[^:]*: 0, ' "$out/steps.txt"
