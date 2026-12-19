#!/bin/bash
# Round 3: do the actuator's extra arguments change the strength, and is a late claim
# (after 3 mm along the edge) with the cursor put back visible? Logged to results/round3-*.log.
set -uo pipefail
cd "$(dirname "$0")"

mkdir -p results
LOG="results/round3-$(date +%Y%m%d-%H%M%S).log"
BIN=.build/release/tapspike
APP=build/tapspike.app

section() { printf '\n\033[1m==== %s ====\033[0m\n' "$*" | tee -a "$LOG"; }
say() { echo "$*" | tee -a "$LOG"; }
ask() { local a; read -r -p "  ? $1 " a; printf '  ? %s\n  answer: %s\n' "$1" "${a:--}" >> "$LOG"; }
skip() { local a; read -r -p "  Run this part? [Y/n] " a; [[ "$a" =~ ^[nN] ]]; }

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

say "tapspike round 3 $(date), $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
./make-app.sh | tee -a "$LOG"
say "(If macOS asks for the permission again: turn 'tapspike' on in System Settings, then continue.)"

if [[ "${1:-}" != "gate" ]]; then  # ./round3.sh gate: only part 2
section "1/2 Haptics A/B (about 3 minutes)"
say "Finger resting lightly on the trackpad. Each pair: A = normal pulse, B = the same pulse with"
say "one setting changed. Answer + (B stronger), - (B weaker), = (same), 0 (B not felt), r (again)."
if ! skip; then "$BIN" haptic compare --ids 6 2>&1 | tee -a "$LOG"; fi
fi

section "2/2 Late claim and putting the pointer back (4 variants, 30 s each)"
say "All variants: 12 mm edge strip, palms ignored. Slider ticks use id 4, the ends (1/16, 16/16) id 1."
say "Before each variant, park the pointer on an empty spot (e.g. this terminal window)."
say "In each variant:"
say "  a) slide along the RIGHT edge a few times, all the way to the top and bottom (feel the end stop),"
say "  b) click and tap a few times at the right edge,"
say "  c) use the trackpad normally in the middle."
say "Watch the pointer: does it stay still, jump back once, flicker, or disappear?"
for variant in \
  "warp, claim on touch-down|--hold warp --claim-after-mm 0" \
  "warp, claim after 3 mm|--hold warp --claim-after-mm 3" \
  "hide, claim on touch-down|--hold hide --claim-after-mm 0" \
  "hide, claim after 3 mm|--hold hide --claim-after-mm 3"; do
  name=${variant%%|*}; args=${variant#*|}
  say ""
  say "--- variant: $name"
  read -r -p "  Press Return to start. " _
  # shellcheck disable=SC2086
  run_app gate --seconds 30 --quiet --edge-mm 12 --palm-mm 12 --tick 4 --stop 1 $args
  ask "[$name] a) Pointer while sliding: still / jumped back once / flickered / disappeared / moved?"
  ask "[$name] b) Clicks and taps at the edge: did they work as normal clicks?"
  ask "[$name] c) Normal use in the middle OK? Anything else odd (Dock, hot corners, hover)?"
done
ask "Ticks (id 4) vs end stop (id 1): could you tell them apart? Tick strength OK?"
ask "Overall: which variant felt best?"

section "Done"
say "Log: $LOG"
echo "Tell Claude you're done."
