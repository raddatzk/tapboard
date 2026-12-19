#!/bin/bash
# Guided spike session: traces, haptics, event gate, seize. Everything (including your
# answers) is logged to results/session-*.log for SPIKE.md.
set -uo pipefail
cd "$(dirname "$0")"

mkdir -p results traces
LOG="results/session-$(date +%Y%m%d-%H%M%S).log"
BIN=.build/release/tapspike
APP=build/tapspike.app

section() { printf '\n\033[1m==== %s ====\033[0m\n' "$*" | tee -a "$LOG"; }
say() { echo "$*" | tee -a "$LOG"; }
ask() { local a; read -r -p "  ? $1 " a; printf '  ? %s\n  answer: %s\n' "$1" "${a:--}" >> "$LOG"; }
skip() { local a; read -r -p "  Run this part? [Y/n] " a; [[ "$a" =~ ^[nN] ]]; }

# Runs the app bundle via LaunchServices (so permissions belong to tapspike) and shows its output live.
run_app() {
  local out; out=$(mktemp)
  open -W -n --stdout "$out" --stderr "$out" "$APP" --args "$@" &
  local pid=$!
  tail -n +1 -f "$out" & local tail_pid=$!
  wait "$pid"
  # `open -W` sometimes can't block on a process that starts and exits quickly; wait for it by name too.
  while pgrep -f "tapspike.app/Contents/MacOS/tapspike" >/dev/null; do sleep 0.3; done
  sleep 0.5; kill "$tail_pid" 2>/dev/null
  cat "$out" >> "$LOG"; rm -f "$out"
}

say "tapspike session $(date), $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
./make-app.sh | tee -a "$LOG"

section "1/4 Touch traces (about 2 minutes)"
say "Ten short scenarios. Each: read the prompt, press Return, do it for 6 seconds."
if ! skip; then "$BIN" record --guided --out traces 2>&1 | tee -a "$LOG"; fi

section "2/4 Haptics"
say "Part A: the private actuator, ids 1-16, one at a time. Describe what you feel."
if ! skip; then "$BIN" haptic actuator --ids 1-16 2>&1 | tee -a "$LOG"; fi
say "Part B: the public API (NSHapticFeedbackManager), without and with a finger on the pad."
if ! skip; then "$BIN" haptic public 2>&1 | tee -a "$LOG"; fi

section "3/4 Event gate (right edge claims the touch)"
say "First the permission. macOS should ask to allow 'tapspike' (Accessibility / Device Control)."
run_app permissions --request
ask "Did a system dialog appear? What was the permission called in System Settings?"
say "Turn on 'tapspike' in System Settings now (Privacy & Security). Then press Return."
read -r
run_app permissions
ask "Anything odd during the permission step? (Return = no)"
say ""
say "The gate runs 60 s. Please, in this order:"
say "  1. Slide one finger up/down along the RIGHT edge: the pointer should stay still, ticks per step."
say "  2. Use the trackpad normally in the middle: point, click, scroll."
say "  3. Start a TWO-finger scroll at the right edge."
say "  4. Tap and click at the right edge."
say "  5. Start a one-finger move at the right edge and go into the middle (pointer stays still: by design)."
say "  6. Type something while resting your palms as usual."
read -r -p "  Press Return to start the gate. " _
run_app gate --seconds 60
ask "1) Right-edge slide: did the pointer move at all (jitter at the start)? Ticks felt per step?"
ask "2) Normal use in the middle: any lag or anything different from normal?"
ask "3) Two-finger scroll from the edge: did it scroll normally, or stall at the start?"
ask "4) Tap/click at the right edge: anything happen that shouldn't?"
ask "6) Typing with palms: any slider output or ticks you didn't intend?"

section "4/4 Seize (optional, freezes the pointer for up to 8 s)"
say "Opens the built-in trackpad's pointer interface exclusively for 8 s, then releases it."
say "The keyboard keeps working. Move the pointer during the test."
if ! skip; then
  run_app seize --seconds 8
  ask "Did the pointer stop while seized? Did clicks/scrolling stop?"
fi

section "Done"
say "Log: $LOG"
say "Traces: $(ls traces | wc -l | tr -d ' ') files in traces/"
echo "Tell Claude you're done."
