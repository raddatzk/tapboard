#!/bin/bash
# Round 2: haptics again (finger resting), a force-click trace, and three ways to keep the
# pointer still while a touch is claimed. Logged to results/round2-*.log.
set -uo pipefail
cd "$(dirname "$0")"

mkdir -p results traces
LOG="results/round2-$(date +%Y%m%d-%H%M%S).log"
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

say "tapspike round 2 $(date), $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
./make-app.sh | tee -a "$LOG"
say "(If the app was rebuilt, macOS may ask for the permission again: turn 'tapspike' on in System Settings.)"

section "1/3 Haptics, private actuator (ids 7-14 don't exist on this trackpad)"
say "Rest one finger lightly on the trackpad, don't press. Each id says 'pulse in 1 s…', pulses,"
say "then asks: Return = nothing, r = again, or a few words (soft tick / strong click / double / buzz)."
if ! skip; then "$BIN" haptic actuator --ids 1-6,15,16 2>&1 | tee -a "$LOG"; fi

section "2/3 Force click trace"
say "8 seconds: normal clicks AND a few force clicks (press through to the second, deeper click),"
say "near the right and the left edge."
if ! skip; then "$BIN" record --label force-click-near-edge --note "normal and force clicks near the edges" --seconds 8 --out traces 2>&1 | tee -a "$LOG"; fi

section "3/3 Keeping the pointer still (3 variants, 25 s each)"
say "In each variant: slide along the RIGHT edge a few times, then use the trackpad normally in the middle."
say "Watch only the mouse pointer: does it stay still while you slide on the edge?"
for variant in "--tap hid --hold drop" "--hold decouple" "--hold warp"; do
  say ""
  say "--- variant: $variant"
  read -r -p "  Press Return to start. " _
  # shellcheck disable=SC2086
  run_app gate --seconds 25 --quiet $variant
  ask "[$variant] Edge slide: pointer still / jitter at the start / moved normally? Normal use afterwards OK?"
done

section "Done"
say "Log: $LOG"
echo "Tell Claude you're done."
