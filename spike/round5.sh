#!/bin/bash
# Round 5: "hold early, decide late" only, one task at a time, with a wider strip (20 mm),
# a sound when the finger lands in the strip, and the decision for every edge touch printed live.
set -uo pipefail
cd "$(dirname "$0")"

mkdir -p results
LOG="results/round5-$(date +%Y%m%d-%H%M%S).log"
APP=build/tapspike.app

say() { echo "$*" | tee -a "$LOG"; }
ask() { local a; read -r -p "  ? $1 " a; printf '  ? %s\n  answer: %s\n' "$1" "${a:--}" >> "$LOG"; }

run_app() {
  local out; out=$(mktemp)
  open -W -n --stdout "$out" --stderr "$out" "$APP" --args "$@" &
  local pid=$!
  tail -n +1 -f "$out" & local tail_pid=$!
  wait "$pid"
  while pgrep -f "tapspike.app/Contents/MacOS/tapspike" >/dev/null; do sleep 0.3; done
  sleep 0.5; kill "$tail_pid" 2>/dev/null
  cat "$out" >> "$LOG"; rm -f "$out"
}

step() {
  local title=$1 todo=$2 expect=$3
  printf '\n\033[1m==== %s ====\033[0m\n' "$title" | tee -a "$LOG"
  say "Words:   apple   banana   cherry   orange   lemon   mango   peach"
  say "Do:      $todo"
  say "Expect:  $expect"
  say "A 'Tink' sound means the finger landed in the edge strip. Each edge touch prints what"
  say "tapboard decided: 'click passed', 'claim' (slider), 'released' (pointer move), 'no claim'."
  read -r -p "  Pointer on a word? Press Return to start (20 s). " _
  run_app gate --seconds 20 --no-bars --cue --edge-mm 20 --palm-mm 12 --tick 4 --stop 1 --hold hybrid --claim-after-mm 3
}

say "tapspike round 5 $(date), $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
./make-app.sh | tee -a "$LOG"
say "Variant B only (hold early, decide late). The edge strip is 20 mm wide this time (about two"
say "finger widths from the right edge of the trackpad), so it's easier to hit."

step "1/4 Slider" \
  "slide up and down along the RIGHT edge, several times" \
  "pointer stays still; ticks; maybe a tiny jump at the start"
ask "1) Pointer: still? A jump at the start, and how big?"

step "2/4 Double-click" \
  "double-click with the finger at the RIGHT edge (wait for the Tink), several times" \
  "the word under the pointer gets selected; 'click passed' printed"
ask "2) Did the word get selected? Did the output say 'click passed'?"

step "3/4 Press and drag" \
  "press at the RIGHT edge, hold the click and drag into the middle, several times" \
  "text gets selected from the pointer on"
ask "3) Did text get selected? Anything odd?"

step "4/4 Pointer move from the edge" \
  "WITHOUT clicking, start a normal pointer move at the RIGHT edge and go into the middle" \
  "the pointer follows, perhaps a little late; 'released' printed"
ask "4) Did the pointer follow? Sticky or delayed? How did it feel?"

ask "Overall: would you keep 'hold early, decide late' for tapboard?"
say ""
say "Log: $LOG"
echo "Tell Claude you're done."
