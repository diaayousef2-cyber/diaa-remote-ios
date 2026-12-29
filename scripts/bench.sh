#!/bin/bash
# Runs on GitHub's Mac (.github/workflows/bench.yml): waits for work, does it, sends the results, waits again.
# Work is bench-task.txt in the last commit of bench/<place>/next: the round's name, the commit of the source, then a
# step a line (scripts/bench-step.sh), or "end". The Mac stays until it is told to end or GitHub's 6 hours are near.
set -uo pipefail
cd "$GITHUB_WORKSPACE"
prefix=${GITHUB_REF_NAME%/start}; case $prefix in bench/[1-4]) ;; *) echo "Not a place: $prefix" >&2; exit 2;; esac
address="https://x-access-token:$BENCH_TOKEN@github.com/$GITHUB_REPOSITORY.git"; unset BENCH_TOKEN
until=$((BENCH_SINCE + 20700)); results="$RUNNER_TEMP/results"; now="$RUNNER_TEMP/now.txt"; alive="$RUNNER_TEMP/alive"
stage() { printf '[%s UTC] %s\n' "$(date -u '+%H:%M:%S')" "$*"; }
publish() { # folder, branch: the folder as the only commit of its branch
  ( cd "$1" && rm -rf .git && git init -q && git add -A && git -c user.name=bench -c user.email=bench@localhost commit -qm "$2" &&
    git push -qf "$address" "HEAD:refs/heads/$prefix/$2" ) 2>&1 | grep -v 'x-access-token'
}
send() { find "$results" -type f -size +90M -delete; publish "$results" results; }

mkdir -p "$alive"; echo "starting" > "$now"
# A sign of life every two minutes: a Mac without memory says nothing any more, and no log can be read before the end.
( while :; do
    { date -u; cat "$now"; uptime; memory_pressure -Q | tail -1; ps -Aro %cpu=,rss=,comm= | head -8 | sed 's|/.*/||'; } > "$alive/alive.txt" 2>/dev/null
    publish "$alive" alive >/dev/null; sleep 120
  done ) & beat=$!; trap 'kill $beat 2>/dev/null' EXIT

rm -rf "$results"; mkdir -p "$results/0-boot"
case $prefix in
*/[12]) OUT="$results/0-boot" bash scripts/bench-step.sh quiet </dev/null;;
*) # A simulator that did not start is started again on this Mac, which is kept in any case.
  for try in 1 2 3; do
    echo "starting the simulators, try $try" > "$now"
    OUT="$results/0-boot" bash scripts/bench-step.sh boot </dev/null && break
    stage "Simulators not ready"; xcrun simctl shutdown all
  done;;
esac
echo start > "$results/commit.txt"; send; echo waiting > "$now"; stage "Ready for work"

last=; first=1
while [ "$(date +%s)" -lt $until ]; do
  if ! head=$(git ls-remote "$address" "refs/heads/$prefix/next" 2>/dev/null | cut -f1); then sleep 15; continue; fi
  if [ -z "$head" ] || [ "$head" = "$last" ]; then first=0; sleep 10; continue; fi
  # The work can be replaced between the two questions: never run the new one under the old name.
  if ! git fetch -q --depth 1 "$address" "$prefix/next" 2>/dev/null || [ "$(git rev-parse FETCH_HEAD)" != "$head" ]; then sleep 10; continue; fi
  # What was sent before this Mac came was for another one.
  if [ $first = 1 ] && [ "$(git log -1 --format=%ct "$head")" -lt "$BENCH_SINCE" ]; then first=0; last=$head; continue; fi
  first=0; git checkout -qf "$head" || { stage "Could not check out $head"; sleep 10; continue; }
  last=$head
  { read -r task; read -r SOURCE; } < bench-task.txt; export SOURCE
  stage "Round $task, source $SOURCE"; rm -rf "$results"; mkdir -p "$results"; echo "$head" > "$results/commit.txt"
  if [ "$task" = end ]; then echo end > "$results/done.txt"; send; break; fi
  n=0
  while read -r kind what; do
    [ -n "$kind" ] || continue
    n=$((n + 1)); step=$n-$kind; export OUT="$results/$step"; mkdir -p "$OUT"
    echo "$task: $step $what" > "$now"; began=$SECONDS
    # Not from the list of steps: a step would swallow the others.
    bash scripts/bench-step.sh "$kind" "$what" </dev/null; status=$?
    echo "$kind $what: $status, $((SECONDS - began)) s$(sed 's/^/, /' "$OUT/summary.txt" 2>/dev/null)" | tee -a "$results/steps.txt"
    send
  done < <(sed 1,2d bench-task.txt)
  echo ready > "$results/done.txt"; send; echo waiting > "$now"
done
stage "The bench closes"
