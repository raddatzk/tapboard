# tapboard spike – results

18 Dec 2026 · macOS 27.2.1 (26B131), MacBook built-in trackpad (family 111, 156 × 96 mm, Force Touch). No external Magic Trackpad was available.

The spike is a throwaway Swift package (`tapspike`, a C shim that `dlopen`s `MultitouchSupport.framework` plus a CLI). Two guided sessions with a person at the trackpad: `interactive.sh` (traces, haptics, event gate, seize) and `round2.sh` (haptics again, force clicks, three ways to hold the pointer). Raw logs including the answers: `results/`. Touch traces: `traces/*.json` (11 scenarios, usable as test fixtures for `TapboardCore`).

## Summary

| Question (CONCEPT.md, "Notes for building") | Result |
| --- | --- |
| Can we read raw multitouch frames? | **Yes, without any permission.** All 13 symbols resolve, `MTTouch` is 96 bytes, frames arrive every 8 ms (125 Hz). |
| Can a touch that starts at the edge be kept from moving the pointer? | **Yes, but only by warping the cursor back.** Dropping events (session or HID tap) and `CGAssociateMouseAndMouseCursorPosition` do not stop the cursor. |
| Is there a race between the touch frame and the pointer event? | **No.** The touch-down frame always arrived before the touch's first pointer event (round 2: 0 of 50 touches; median lead 16–40 ms, minimum 0.1 ms). |
| Latency added by the event tap | **Negligible:** median < 0.01 ms per event, rare outliers up to 3.6 ms (9 ms with warping). |
| Haptics | **Private actuator works:** ids 1–6 are felt; 7–14 don't exist; 15/16 felt like nothing. The public API is weak and only works with a finger on the pad. |
| Silence one trackpad, keep its frames (seize) | **No:** seizing the pointer interface stops the pointer, clicks and scrolling, but also every multitouch frame. |
| Permissions | One: "Gerätesteuerung und Datenzugriff" (Device Control and Data Access) for the event tap. Frames need none. |

## Details

### Multitouch frames

- `MTDeviceCreateList`, `MTRegisterContactFrameCallback`, `MTDeviceStart`, device info and actuator functions all resolve via `dlsym`. The device's `Multitouch ID` from the IORegistry is the id `MTDeviceGetDeviceID` returns.
- Works from an unprivileged process (no Accessibility, no Input Monitoring granted, launched from the terminal panel).
- Coordinates: normalized 0…1, **origin bottom-left** (y grows upwards). Millimetre coordinates are centred horizontally.
- Per touch: position, velocity, contact size (`zTotal`), density, ellipse (major/minor axis in mm, angle), finger and hand ids, a path index that is stable for the touch.
- State sequence of a normal touch: `startInRange (1)` → `makeTouch (3)` → `touching (4)` → `breakTouch (5)` → `outOfRange (7)`; palms also show `hoverInRange (2)` and `lingerInRange (6)`.
- The framework prints `*** Recognized (0x6f) family*** (30 cols X 22 rows)` to stdout when a device starts (harmless, but noisy in logs).

### Values from the traces (defaults for v0.1)

| Measurement | Values | Default |
| --- | --- | --- |
| How far from the edge a slide starts and stays | Left/right: ≤ 6 % of the width (≤ 9 mm). Top/bottom: up to 12 % of the height (≈ 12 mm), one bottom swipe started at 10.6 % | **Edge strips in millimetres, ≈ 12 mm**, not a fraction (8 % of the height is only 7.7 mm: too narrow at top and bottom) |
| Palm vs finger (major axis) | Fingers 7.4–10.4 mm, palms 13.3–22 mm | **Ignore contacts with a major axis > 12 mm.** Palms while typing touched down *inside* the right strip (x = 0.94), so this filter is required |
| Second finger of a two-finger scroll | 0–24 ms after the first (mostly the same or next frame) | **Wait ≈ 30 ms** before claiming |
| Movement along the edge during a slide | after 50 ms: 1–5 % of the edge, after 100 ms: 3–11 % | **Claim after ≈ 3 mm along the edge** (reached in 50–100 ms) |
| Clicks at the edge | Finger moves < 1 mm typically, up to 11 mm when pressing hard | Movement *along* the edge beats a pure distance check; clicks pass until then |
| Corner double tap | Tap 30–60 ms; within a pair 124–172 ms apart, pairs > 500 ms apart | **Double-tap window ≈ 250 ms** |
| Normal pointing near the right edge | Touch-downs at x ≤ 0.90 | No false claims with a 12 mm strip |

### Holding the pointer still

| Variant | Pointer during an edge slide |
| --- | --- |
| Drop events in a session tap (round 1) | Moves normally, although > 1100 `mouseMoved` were dropped: the WindowServer has moved the cursor before the tap sees the event |
| Drop events in a HID tap | Moves normally |
| `CGAssociateMouseAndMouseCursorPosition(false)` while claimed | Moves normally (probably only effective for the frontmost app; tapspike is a background agent) |
| **Warp back** (`CGWarpMouseCursorPosition` to the position at claim time on every dropped move, then re-associate) | **Stays still**; normal use afterwards unaffected |

Consequence for the design: claim on touch-down remembers the cursor position; while claimed, drop the touch's events (so apps get no scroll/gesture/click) **and** warp the cursor back. Because the frame always comes first, the cursor never visibly escapes. With the "claim after 3 mm along the edge" rule, the cursor may have moved a little before the claim; warping back to the *touch-down* position (not the claim position) undoes that. Not yet tried: whether that late warp is visible.

Dropped clicks: tap-to-click and clicks at the edge were dropped while claimed in round 1 and nobody noticed anything wrong. With claim-after-movement, clicks pass anyway.

### Haptics

- **Private actuator** (`MTActuatorCreateFromDeviceID` + `MTActuatorActuate(id, 0, 0, 0)`), finger resting: ids 1–3 "fairly strong", 4–5 "getting weaker", 6 "stronger again", 15 and 16 nothing. Ids 7–14 return `0xE00002F0` (`kIOReturnNotFound`). Without a finger on the pad nothing was noticed.
- The slider ticks in the gate (id 6) were felt per step; feedback: "could be a bit stronger".
- **Public API** (`NSHapticFeedbackManager`): nothing without a finger on the pad; with a finger, all three patterns (generic, alignment, levelChange) feel alike, "a bit lighter than a light click". Not enough for detents that differ.
- Not explored: the meaning of the three extra actuator arguments (they may control strength).

### Seize

`IOHIDDeviceOpen(…, kIOHIDOptionsTypeSeizeDevice)` on the built-in trackpad's pointer interface (usage 1:2) succeeds once Input Monitoring is granted. The pointer, scrolling and the click (including its haptic click) stop, **and no multitouch frames arrive** while seized. Unusable for the dedicated surface on the built-in pad. Untested on an external Magic Trackpad (different transport and driver).

Alternative for the dedicated surface: the warp approach also works per device, because the frames say which trackpad a touch is on. A touch on the dedicated pad is always claimed and the cursor warped back. Open: two trackpads touched at the same moment.

### Force click

Neither contact size nor density separates a force click from a normal click (normal: size ≤ 0.82, density ≤ 1.48; with force clicks: size ≤ 0.96, density ≤ 1.77, overlapping). The force sensors are not in the multitouch frame. The system's pressure events (`NSEvent` type `pressure`, with a stage) were in the tap's mask but never arrived in the session tap. A force-click trigger needs another source; deferred.

### Permissions

- Frames: none.
- Event tap (`CGEvent.tapCreate`, active): the dialog appeared; in System Settings the permission is called **"Gerätesteuerung und Datenzugriff"** (Device Control and Data Access), as in the pilcrow spike. After granting it, `AXIsProcessTrusted`, `CGPreflightListenEventAccess` and `CGPreflightPostEventAccess` all reported true.
- The app was signed with the Apple Development identity; a rebuilt app kept its permission (round 2 needed no new grant).
- When launched from a terminal, the permission belongs to the terminal. The spike therefore runs as `build/tapspike.app` via `open`, so the grant belongs to tapspike.

## Round 3: late claim, hiding, actuator arguments

`round3.sh`, same evening. The gate now uses a 12 mm strip, the palm filter (12 mm), tick id 4 and end-stop id 1. Logs: `results/round3-*.log` (part 1 in the first file, part 2 repeated in the second).

### Pointer and clicks

| Variant | Pointer while sliding | Clicks at the edge | Measured |
| --- | --- | --- | --- |
| Warp, claim on touch-down | Still | **Don't work**: every edge click is claimed and dropped (28 of 30 dropped) | Drift 0 pt |
| Warp, claim after 3 mm | **Jumps back once** (small), then still | **Odd**; see below | Claim 32–1000 ms after touch-down (median 190 ms); drift before the claim up to 14 pt; 17 edge touches passed as clicks |
| Hide, claim on touch-down | Visible and moving, sometimes put back on release, sometimes not | "Very strange" | `CGDisplayHideCursor` has no effect from a background agent |
| Hide, claim after 3 mm | Same as above | Same | Drift up to 233 pt |

Findings:

- **Hiding the cursor doesn't work** for a background app; drop it.
- **Claiming on touch-down** keeps the cursor perfectly still but swallows every click at the edge.
- **Claiming late** lets clicks through, but the cursor visibly jumps back once (up to 14 pt), and clicks behave oddly. Likely cause: pressing a click moves the finger up to 11 mm (round 1 traces), so a click often crosses the 3 mm threshold mid-press. Its `mouseDown` has passed, then the claim drops the `mouseUp`, and the app sees a held button. **Rule needed: a touch whose button went down is a click and is never claimed; never drop a `mouseUp` whose `mouseDown` passed.**

Proposal for v0.1, not yet tested — **hold early, decide late:** from the touch-down in a strip, warp the cursor back (no drift, no jump), but let clicks through. After ≈ 3 mm along the edge with no button down, it becomes a slider and its events are dropped. A button press makes it a click (pass everything, stop holding). Movement away from the edge releases the hold. Cost: a pointer move that starts inside the strip and heads into the screen is held for the first few millimetres (rare: pointing touch-downs were ≥ 15 mm from the edge).

### Actuator arguments (id 6, A/B against `(0, 0, 0)`)

| B | Felt |
| --- | --- |
| arg1 = 1, 2 | same (after several repeats) |
| arg2 = 0.5 | weaker |
| arg2 = 1, 2, 5 | **stronger** |
| arg3 = 0.5 | stronger |
| arg3 = 1 | same |
| arg3 = 2, 5 | weaker |

A single subjective run. arg2 looks like an intensity (≥ 1 stronger); arg3 is inconsistent; arg1 does nothing noticeable. Worth a second, blind run before relying on it. Tick id 4 against end-stop id 1 in the slider: "distinguishable, strength fine".

## Rounds 4 and 5: hold early, decide late

`round4.sh` compared claiming on touch-down (A) with the new mode `--hold hybrid` (B), with real clicks on words in the terminal; `round5.sh` repeated B task by task, with a 20 mm strip, a "Tink" when a finger lands in the strip, and every decision printed live.

| Task (B, round 5) | Result | Measured |
| --- | --- | --- |
| Slide along the edge | Pointer still (person unsure about a tiny jump at the start) | Claim 48–178 ms after touch-down, drift before the claim ≤ 1 pt |
| Double-click at the edge | **Word selected**, "click passed" | |
| Press and drag from the edge | **Text selected** | 14 clicks and 271 drag events passed, none dropped |
| Pointer move starting at the edge | **Follows, with a short delay** | Held 87–214 ms (median 119 ms) before the hold was released |

In round 4 variant A swallowed every edge click (as expected), and B passed 35 clicks and 238 drag events. The person's doubts in round 4 had another cause: very close to the edge the trackpad itself registers no click.

Open tuning: the release delay of a pointer move from the edge (median 119 ms) is noticeable. A smaller release distance than 3 mm or a direction test from the first frames would shorten it.

### Actuator arguments, blind

Ten trials with id 6, random order, each variant twice: **both runs of every variant agreed.** arg2 = 1: same; arg2 = 2 and 5: stronger; arg3 = 0.5: stronger; arg3 = 2: weaker. So arg2 ≥ 2 raises the strength (a "haptic strength" setting is possible); arg3 behaves inversely, perhaps a duration or sharpness.

## Round 6: grazing palms (20 Dec 2026)

`round6.sh`, after a report that the ball of the hand barely touching the right edge still triggered it. Traces: `palm-light-right-edge` (four contacts, of which one reached the surface; the others only hovered, states 1–2) and `light-finger-right-edge` (13 touches as light as possible). One palm was too few: a first rule from it (wider than 7.5 mm and longer than 10 mm while light) missed most palms in use. The app's debug log of 52 grazing touches in a row gave the real spread.

| At touch-down, density below 0.65 | Width | Length |
|---|---|---|
| Grazing palms in use (52, log) | 6.3–10.6 mm | 10.0–14.4 mm |
| Light fingertips at the edge (traces) | ≤ 6.7 mm | ≤ 8.6 mm |
| Palms resting while typing (traces) | ≥ 10 mm | ≥ 13.0 mm |

So the **length at landing** tells them apart (limit 9.5 mm), width doesn't. With that limit a second log showed 35 grazing palms, none of which triggered, and five that landed more firmly (density 0.70–0.92, 11.8–14.7 mm long), one of which did; pressed fingers land ≤ 10.2 mm long, so firmer landings count from 11 mm. Later frames don't help: a fast slide smears a finger long. In the middle of the pad it fails: the fingers of fast three-finger swipes land lightly and 10.9–15.3 mm long. macOS's own finger number doesn't help either: 7 for resting palms, but 6 for the grazing one, as for many edge touches of a finger.

## Open-source comparison (18 Dec 2026)

Brink is closed source (built with Rust and Tauri according to its Product Hunt page). Two open, MIT-licensed Swift apps solve the same problem:

- **Kinara** ([0x1p0/kinara](https://github.com/0x1p0/kinara), active): reads frames like we do and freezes the pointer the same way: on acceptance it warps the cursor back to where the finger landed ("undoing the drift before acceptance"), then drops `mouseMoved`/`*Dragged` in a tap and warps back on every move. Two details we lacked:
  - It **never warps inside the tap callback** ("calling back into the window server from inside its own tap can stall both"): the warp is scheduled once on the main queue, coalescing any number of moves. Our spike warped inside the callback, which matches the 7–9 ms outliers in our tap cost.
  - The pointer-movement tap is **installed only while a gesture holds the cursor**, so the app isn't woken on every mouse move. Clicks are tracked per button (`claimedButtons`), like our click rule.
  - Palm rejection judges the contact's **width** (minor axis), not its length: fingertips stay ≤ 8.5 mm wide, but a fast swipe smears one up to 14 mm long, while palms are 15–17 mm wide. Our 12 mm major-axis filter could reject a fast swipe; switch to width (our traces: fingers ≤ 8.9 mm wide, palms ≥ 10.5 mm).
  - Haptics through the public `NSHapticFeedbackManager`.
- **EdgePad** ([forkiron/EdgePad](https://github.com/forkiron/EdgePad)): disassociates the cursor, warps it per frame, and hides it in the background by setting the private SkyLight connection property `SetsCursorInBackground` (`CGSSetConnectionProperty`, "the same technique BetterTouchTool uses"). That explains why our `CGDisplayHideCursor` had no effect.

## Not covered

- External Magic Trackpad (none available): frames, actuator, seize, the dedicated surface.
- Volume, brightness, keyboard backlight and media control APIs.
- Warping outside the tap (Kinara's way) and a width-based palm filter: adopt in v0.1, not re-measured here.
- Interaction with BetterTouchTool or other edge apps.

## Recommendations for v0.1

1. Touch recognition: edge strips ≈ 12 mm; palm filter (see 4); 30 ms multi-finger window; claim after ≈ 3 mm along the edge; double tap within 250 ms.
2. Pointer: "hold early, decide late" (verified in rounds 4–5): hold the cursor from touch-down, pass clicks and drags, drop events only once the touch is a slider, never claim a touch with a button down. Warp from the main queue, coalesced, never inside the tap (Kinara); install the movement tap only while holding. Shorten the release delay for pointer moves that start at the edge.
3. Haptics: private actuator; tick id 4 and end-stop id 1, distinguishable. arg2 ≥ 2 raises the strength (blind-checked): a "haptic strength" setting. The public API is a fallback only.
4. Palm filter on contact **width** (minor axis ≈ 10 mm), not length.
5. Dedicated surface: no seize; per-device warp. Needs a Magic Trackpad to verify before v0.3.
6. Force click: out of v0.1–v0.2; find a pressure source first.
7. `traces/` become the first test fixtures of `TapboardCore`.
