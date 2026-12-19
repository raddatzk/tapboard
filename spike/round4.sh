#!/bin/bash
# Round 4: "hold early, decide late" against claiming on touch-down, with real clicks at the
# edge; then a blind check of the actuator's strength arguments. Logged to results/round4-*.log.
set -uo pipefail
cd "$(dirname "$0")"

mkdir -p results
LOG="results/round4-$(date +%Y%m%d-%H%M%S).log"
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

say "tapspike round 4 $(date), $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
./make-app.sh | tee -a "$LOG"
say "(If macOS asks for the permission again: turn 'tapspike' on in System Settings, then continue.)"

section "1/2 Edge slider vs. clicks (2 variants, 45 s each)"
say "Some words to click on:   apple   banana   cherry   orange   lemon   mango   peach"
say ""
say "Before each variant, put the pointer on one of the words above. Then, all at the RIGHT edge:"
say "  a) slide up and down a few times        -> the pointer should stay still"
say "  b) double-click                          -> the word under the pointer should get selected"
say "  c) press, hold, and drag into the middle -> text should get selected from the pointer on"
say "  d) start a normal pointer move at the edge and go into the middle (no click)"
say "                                           -> the pointer should follow"
say "  e) use the trackpad normally in the middle for a moment"
say "Put the pointer back on a word between the steps if it wandered off."
for variant in \
  "A: claim on touch-down|--hold warp --claim-after-mm 0" \
  "B: hold early, decide late|--hold hybrid --claim-after-mm 3"; do
  name=${variant%%|*}; args=${variant#*|}
  say ""
  say "--- variant $name"
  read -r -p "  Pointer on a word? Press Return to start. " _
  # shellcheck disable=SC2086
  run_app gate --seconds 45 --quiet --edge-mm 12 --palm-mm 12 --tick 4 --stop 1 $args
  ask "[$name] a) slide: pointer still? any jump?"
  ask "[$name] b) double-click at the edge: word selected?"
  ask "[$name] c) press-drag from the edge: text selected?"
  ask "[$name] d) pointer move starting at the edge: did it follow? sticky/delayed?"
  ask "[$name] e) normal use OK?"
done
ask "A vs B: which one would you want in tapboard, and why?"

section "2/2 Blind haptic check (about 2 minutes)"
say "Finger resting lightly. Each trial plays two pulses, '1' and '2', in random order."
say "Say which one was stronger: 1, 2, or = (same). r plays the trial again."
if ! skip; then "$BIN" haptic blind --ids 6 2>&1 | tee -a "$LOG"; fi

section "Done"
say "Log: $LOG"
echo "Tell Claude you're done."
