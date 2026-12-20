#!/bin/bash
# Round 6: palms that only graze the right edge, and the lightest finger slides they must not be
# confused with. The palm filter's 10 mm comes from palms resting while typing (10.5 mm and wider);
# a grazing palm gets through it (field report, 20 Dec 2026).
set -uo pipefail
cd "$(dirname "$0")"

BIN=build/tapspike.app/Contents/MacOS/tapspike
[[ -x "$BIN" ]] || ./make-app.sh

"$BIN" record --label palm-light-right-edge --seconds 15 --out traces \
  --note "Graze the RIGHT edge with the ball of the hand only, as lightly as when it goes wrong: touch, lift, repeat, also moving a little."
"$BIN" record --label light-finger-right-edge --seconds 12 --out traces \
  --note "Slide ONE FINGERTIP along the RIGHT edge as lightly as you can, up and down, lifting in between."

echo
echo "Tell Claude you're done."
