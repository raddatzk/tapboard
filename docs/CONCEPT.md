# tapboard – Concept & Vision

18 Dec 2026 · Kevin Raddatz

## Vision & goal

tapboard is a menu bar app for macOS 26 and later that turns the trackpad into a control surface. Edges become sliders, corners become buttons, and a second Magic Trackpad can become a whole control desk. Every step can be felt through the Force Touch actuator, so it behaves like hardware rather than like a gesture.

**Problem:** The trackpad is the largest input surface on a MacBook, and it does one thing: move the pointer. Volume, brightness, media, scrubbing a timeline or muting a meeting go through the function row, keyboard shortcuts, or a separate device (Stream Deck, Loupedeck, a MIDI controller). Apps like Brink prove that edge sliders work, but they stop at a fixed set of system controls, give no tactile feedback, and can't be extended.

**Idea:** tapboard reads the raw multitouch frames of every trackpad, claims touches that start in a configured zone (an edge strip, a corner, or the whole pad on a dedicated device) before they turn into pointer or scroll events, and maps them to actions. What a zone does depends on the app in front. The actuator gives sliders detents and end stops.

### Principles

- **Invisible until used.** Normal pointing, clicking and scrolling must never suffer. A false trigger is worse than a missed one; defaults are conservative.
- **Feels like hardware.** Every step of a slider, every tap that lands, is confirmed by a haptic tick. You should be able to set the volume without looking.
- **Context over configuration.** Good defaults per app out of the box; profiles are there to change them, not to be required.
- **Everything is an action.** One action model covers built-in controls, keystrokes, Shortcuts, shell, AppleScript, URLs, MIDI and scripts.
- **Local and private.** No network, no account, no telemetry. Touch data never leaves the process and is never logged in release builds.
- **Built for personal use first**, in a shape that can be published later.

### Non-goals (for now)

- No Mac App Store: tapboard needs private frameworks and an active event tap, so it runs without a sandbox and ships through the personal Homebrew tap.
- No replacement for the system gestures (three-finger swipes, Mission Control) or for BetterTouchTool as a whole. tapboard owns zones, not the whole pad (except on a dedicated surface).
- No iPhone or iPad as a surface (see "Later").
- No sync service. Profiles are plain files; pointing the profiles folder at iCloud Drive is enough.
- No support for trackpads without Force Touch beyond "works without haptics".

## Landscape

The edge-slider idea is proven and crowded: Brink (Zerowing Studios), EdgeBar, MacFader, TrackEdge, Slidr, PadRail, Kinara, EdgePad. They converge on the same layout (right edge volume, left brightness, top keyboard light, bottom media, top-right double-tap mute). Brink is closed source (Rust and Tauri); Kinara and EdgePad are open source under MIT, and Kinara solves the pointer problem the way the spike found (see [spike/SPIKE.md](../spike/SPIKE.md), "Open-source comparison"). BetterTouchTool covers gestures broadly but is a configuration tool, not a control surface. Stream Deck, Loupedeck and MIDI controllers are the hardware answer.

tapboard starts at parity with the edge-slider apps (v0.1) and differentiates through what none of them combine:

| Differentiator | Why it matters |
| --- | --- |
| Haptic detents and end stops | Blind operation; feels like a knob instead of a swipe |
| App-aware profiles | The same edge is volume on the desktop, a jog wheel in Resolve, slide control in Keynote |
| Dedicated surface mode | A €80 used Magic Trackpad becomes a Stream Deck/Loupedeck alternative |
| MIDI output | Multi-finger, pressure and position as expressive controller input |
| Scriptable actions | "Hammerspoon for the trackpad": the community can build what we don't |

## Concepts

| Term | Meaning |
| --- | --- |
| **Surface** | A physical trackpad: the built-in one or an external Magic Trackpad. Each is either *shared* (normal pointer use plus zones) or *dedicated* (no pointer, the whole pad is zones). |
| **Zone** | A region of a surface: an edge strip, a corner, a grid cell, an XY area. |
| **Control** | How a zone reads touches: slider, jog, button (tap / double / long), XY pad, pattern, glyph. |
| **Action** | What happens: a built-in control (volume …), a keystroke, a Shortcut, a script, a MIDI message. |
| **Profile** | Maps zones to controls and actions, for one or more apps (by bundle ID). A `default` profile applies everywhere else; app profiles extend it. |
| **Layer** | A temporary set of mappings while a modifier is held (e.g. Fn), like a shift key for the trackpad. |

## Feature areas

### 1. Edge sliders (system controls)

Parity with the existing apps, as the default profile:

| Zone | Control | Action |
| --- | --- | --- |
| Right edge | Slider | Output volume (16 steps, detent per step) |
| Left edge | Slider | Display brightness |
| Top edge | Slider | Keyboard backlight |
| Bottom edge | Swipe | Previous/next track |
| Bottom-left corner | Double-tap | Play/pause |
| Top-right corner | Double-tap | Mute |

A touch belongs to an edge only if it **starts** inside the strip and moves mostly along it (see "Touch recognition").

**Deviation (19 Dec 2026):** play/pause moved from a double tap on the bottom edge to a double tap in the bottom-left corner. A tap with tap to click enabled is also a click wherever the pointer is, so tapboard has to swallow the clicks of every touch that may be one of its taps; across the whole bottom strip that would break tap to click too often, in a 20 mm corner square it is acceptable. Single taps in an active corner therefore do nothing.

### 2. Haptic feedback

- A tick per step (volume step, frame, slide), a stronger one at 0 %, 100 % and at a snap point (50 %, the original value).
- Configurable strength and an "off" switch; degrades silently on trackpads without an actuator.
- A confirmation pulse for taps, so a corner button "clicks" even without a physical click.
- Different patterns tell actions apart (e.g. one pulse for mute on, two for mute off).

### 3. App-aware profiles

The frontmost app picks the profile. First presets:

| App | Zones |
| --- | --- |
| DaVinci Resolve / Final Cut | Bottom edge: jog (one frame per detent), right edge: timeline zoom, corner: play/pause, layer: color-wheel nudges |
| Figma / Sketch | Right edge: zoom, bottom: switch frames/pages |
| Browser | Bottom edge: switch tabs, left edge: history back/forward |
| Keynote / PowerPoint | Bottom edge: next/previous slide, right edge: scroll presenter notes |
| Zoom / Meet / Teams | Top-right corner: **push-to-talk** (mic open while the finger rests), double-tap: toggle mute, left edge: mic level |
| IDE (IntelliJ, Xcode) | Bottom edge: navigate back/forward, corner: run, layer: step over / into |

### 4. Corners, taps and patterns

- Four corners × single / double / long tap = **12 buttons** without any extra hardware.
- **Tap rhythms** (short-short-long …) as a larger vocabulary.
- **Glyphs:** hold Fn and draw a letter on the pad (`M` = Mail, `T` = Terminal, …).
- Every one of these triggers any action, so tapboard doubles as a macro pad.

### 5. Dedicated surface (second Magic Trackpad)

An external Magic Trackpad stops moving the pointer and becomes a control desk:

- Grid layouts (e.g. 3×2 buttons, two faders, one XY pad), with **pages** switched by a swipe.
- A Liquid Glass **overlay** shows the current layout and labels while a finger rests on the pad, and fades out after.
- Profiles apply here too: the desk changes with the app.
- *As built (19 Dec 2026):* `grid:` takes pages (`pages: [...]`), each with `cells` and `controls`: a `fader` (a level or `{ cc: }`, along its longer side, absolute like a real fader: the value jumps to the finger) or an `xy` pad (two outputs). Faders tick on 16 level steps or 32 MIDI detents. Two fingers swiping ≥ 15 mm sideways switch pages. The overlay (Settings → General → On screen) shows the page with labels, fader levels and the XY point while a finger is on the pad, and fades out 0.9 s after the last lift. Untested on a real Magic Trackpad.
- **Numpad** (idea 18 Dec 2026): a built-in layout that turns the pad into the number block a MacBook lacks — a 4×5 grid (0–9, decimal point, operators, Enter, Backspace), a haptic tick per key press, and a faint printed or stick-on overlay as an optional aid. Typing without looking only works if keys are hit reliably, so the grid needs generous cells, rejection of resting fingers, and a key repeat on long press. Emits real key events (keypad key codes), so it works in every app, spreadsheets included.

### 6. MIDI controller

- A virtual CoreMIDI source "tapboard", visible to Logic, Ableton, Bitwig and others.
- Edges and grid faders send CC; XY pads send two CCs; pressure sends aftertouch; per-finger notes with MPE as a stretch goal.
- MIDI learn in the DAW works because tapboard sends on touch.

### 7. History scrubbing

- **Undo scrub:** slide along an edge to step through undo/redo, one detent per step.
- **Clipboard history:** slide to browse recent clipboard items in a small overlay, lift to paste.
- **Window and space switching:** slide through windows of the current app with a live preview.
- *As built (19 Dec 2026):* edge controls `clipboard` and `windows` (also in the edge dialog of the app window). The clipboard history keeps the last 20 texts (5–100 in Settings → General, with Clear History) in memory only, is watched only while some layout uses it, and skips items marked concealed or transient (nspasteboard.org); the lift pastes with ⌘V. Windows come from the accessibility API, titles only: a live preview needs screen recording, and spaces have no public API, so both are left out. A list HUD next to the edge shows the items; one detent per 6 mm. *Changed 19 Dec 2026 (field feedback: once you had slid, every lift pasted something):* the list starts on a first row "Don't paste" / "Don't switch" (`HistoryScrub`, rule tests in `HistoryScrubTests`): one detent forward is the newest item, sliding back to the top and lifting does nothing.

### 8. Scriptable platform

- Actions can be small JavaScript scripts (JavaScriptCore) with an API for zones, values, haptics, the HUD and the frontmost app.
- Profiles and scripts are files that can be shared as presets ("Resolve colorist", "Podcast editing").
- Examples in the repo: Home Assistant (dim a light on an edge), Shortcuts, a Pomodoro timer on a corner.
- *As built (19 Dec 2026):* the community presets in [presets/](../presets/) include Home Assistant, Shortcuts (with rhythms and glyphs), Pomodoro (a `jsFile:` script), a control desk for a second trackpad and history scrubbing; a test reads each without warnings. Script API: `run`, `key`, `hud`, `haptic`, `log`, `level`/`setLevel`, `midi`, `app`, `profile`, `zone`, `state`. A run is stopped after 0.5 s.

### 9. Accessibility

- Large zones and one-handed operation as an alternative to key combinations.
- Optional spoken feedback (VoiceOver announcements) for value changes.
- Longer timings for double-tap and long-press.
- *As built (19 Dec 2026):* Settings → General → Accessibility: VoiceOver announcements of levels (at the end of a slide) and actions. Tuning allows edges up to 20 mm, corners 12–30 mm, double taps up to 600 ms and long presses 0.3–1.5 s. The trackpad drawing in the app window has a zone list under it that opens the same dialogs, for VoiceOver.

## UX

tapboard lives only in the menu bar. The trackpad itself is the main interface; the Mac UI is for feedback and setup.

*Refresh (19 Dec 2026):* ideas and a roadmap for a UI refresh are in [UX.md](UX.md); refreshes 1–3 are built: a live trackpad drawing used everywhere, zones edited in an inspector with undo, an action library, an activity timeline that explains decisions, a menu bar popover (the plain menu on right-click), a preset gallery and a three-step onboarding.

### Menu bar icon

- A trackpad-like symbol; greyed out while paused, a dot while a permission is missing. *As built:* the app icon in one colour, drawn in `MenuBarIcon` (the pad with the slider and the tap; until 1.0.1 a pointing finger). Filled while on, outlined while off or paused, slashed (without the tap) while an excluded app is in front. The popover's header shows the same glyph.
- Menu: on/off, current profile (and which app picked it), "Pause for 1 hour", Settings…, version, Quit. *Added:* "Show Layout", which shows the shared trackpad's edges and corners in the overlay for four seconds.

### HUD

- While a slider moves, a small Liquid Glass HUD near the matching screen edge shows the value (the system volume HUD can't be driven by third-party apps, so tapboard draws its own).
- Taps show a short confirmation with the action's name. Both can be turned off.

### Settings and zone editor

- **Surfaces:** each trackpad with its role (shared / dedicated).
- **Zone editor:** a drawing of the trackpad with zones to drag and resize; a live view of the fingers on the real pad, so it's obvious what tapboard sees.
- **Profiles:** list per app, "Edit as file", reveal the profiles folder.
- **Tuning:** edge width, sensitivity, double-tap and long-press timing, haptic strength, typing guard.
- Launch at login (`SMAppService`).
- *Zone editor (19 Dec 2026, first version):* the Layout tab of Settings started with a drawing of the trackpad at its real proportions; zones are edges and corners of fixed shape, so "drag and resize" means the edge width and the corner size, not free rectangles. Profiles tab: Import… (files or folders, also by dropping), Export… per profile (with its scripts), and a selectable profiles folder.
- *App window and Settings (19 Dec 2026, redesign):* **the app has its own window** ("Open tapboard…" in the menu, ⌘O, or opening tapboard again from Finder or Spotlight; while it is open tapboard has a Dock icon and a menu bar). A sidebar lists **Standard** (the layout under every app) and the **profiles** (with the app's icon, "All apps" for `match: "*"`, a dot on the one in use, unreadable files in red); + adds a profile for an app or for all apps, the bundled presets, or imports files; the folder menu shows or changes the profiles folder. The detail shows the selected layout in three parts: **Trackpad** (the drawing; clicking a zone opens its dialog; a list of the zones under it, also for VoiceOver), **Letters** (glyphs) and **Second Trackpad** (pages: name, columns, rows, buttons, faders and XY pads, add/move/remove pages, start from the numpad or a mixer). The **dialogs** cover everything a profile can say: an edge is off, a level slider, steps (jog, with presets such as undo/redo and zoom), a swipe (own distance optional), a MIDI controller (with a test sweep) or history; a corner has tap, double tap, long press, a held key and rhythms. Every action can be a system action, a key (recorded by pressing it, or typed), a Shortcuts shortcut (picked from `shortcuts list`), a URL or app, shell, AppleScript or JavaScript, with a Try button. In a profile, every zone can be "Use Standard". A profile's header edits its name, its apps and what it builds on (`extends`), lists its warnings, and has Edit as File, Duplicate, Export and Move to Trash. **Settings** (⌘,) keep General (login, haptics with a test, trackpad roles, on-screen feedback, excluded apps, accessibility), Tuning, MIDI & Scripts (test sweep, script log) and Diagnostics (other trackpad tools, the live touch view, reading every control).
- *Deviation (19 Dec 2026):* the first zone editor never wrote profile files, to keep YAML comments. **The app now edits profiles and writes their YAML** (`Profile.yaml` in the Profiles module; a test reads every preset and example back unchanged, and scripts loaded with `jsFile:` stay files). A file with comments loses them on the first save from the app, so the app asks first ("Save", "Edit as File", "Cancel"). The standard layout is a full layout now, saved as YAML in the settings (`layoutYAML`); without it, the edge and corner menus of earlier versions still apply.

### Onboarding

- Walks through the permissions with deep links into System Settings and explains what to enable there by hand (the pilcrow spike showed that the macOS 27 names and dialogs differ from earlier versions).
- A short **practice mode**: try each edge and corner, with the live finger view, before tapboard goes live.

## Touch recognition

The core problem is telling an intentional edge gesture from normal use. *Revised after the spike (18 Dec 2026):* the defaults below come from recorded traces; details and numbers in [spike/SPIKE.md](../spike/SPIKE.md).

- **Origin rule:** a touch can only be claimed by a zone if it touches down inside that zone. A scroll that drifts into an edge is never claimed. Edge strips are measured in **millimetres (default ≈ 12 mm)**, not as a fraction: top and bottom slides started up to 12 mm from the edge, which 8 % of the height (7.7 mm) missed.
- **Single finger:** two or more fingers on the pad mean normal gestures; tapboard steps back. The second finger of a scroll arrives 0–24 ms after the first, so a touch is not claimed before a **≈ 30 ms** window has passed.
- **Direction rule:** a slider claims the touch only once it has moved **≈ 3 mm along the edge** (reached 50–100 ms into a real slide). Clicks and taps at the edge never get there and pass through untouched.
- **Palm rejection:** contacts **wider than ≈ 10 mm** (minor axis) are ignored, and stay ignored until they lift (fingers measured ≤ 8.9 mm wide, palms ≥ 10.5 mm). Width, not length: a fast swipe smears a fingertip up to 14 mm long (Kinara's measurements). Required: resting palms touched down *inside* the right edge strip while typing.
  *Added 20 Dec 2026 (field report, spike round 6):* a palm that only grazes the edge is as narrow as a finger (6.3 mm and up), but lands long. In the edge strips and corners, a contact that **lands lightly (density below 0.65) and longer than 9.5 mm** is a palm too: light fingertips at the edge land ≤ 8.6 mm long, 52 grazing palms in use ≥ 10.0 mm. A firmer landing counts from 11 mm (pressed fingers ≤ 10.2 mm, five firmer palms ≥ 11.8 mm). Only the landing counts, because a fast slide smears a finger long later. Not used on a dedicated trackpad, where fast multi-finger swipes land just as long.
- **Typing guard:** zones ignore touch-downs for a short time after a key press (not measured yet; the palm filter covered the recorded typing). *As built (19 Dec 2026):* 300 ms by default, 0–1000 ms in Tuning; the time of the last key press comes from `CGEventSource.secondsSinceLastEventType`, which needs no extra permission (self-test reads it). Keys tapboard posts itself don't count.
- **Double tap:** within ≈ 250 ms (pairs measured 124–172 ms apart, separate pairs > 500 ms).
- **Split edges** (20 Dec 2026, asked for after the grazing palms): an edge can be split in the middle, each half with its own control or none, e.g. volume only on the lower half of the right edge, where no palm rests. The origin rule applies per half: a slide belongs to the half it starts in and may run past the middle; a touch that starts in an unused half is normal trackpad use. Always two equal halves, so the drawing stays readable and profiles need no measures. In code `EdgeZone.split(lower:upper:)`, so profiles inherit and replace an edge as a whole, as before.
- **Corners and edges don't overlap** (changed 19 Dec 2026, field log): a touch that starts in a corner with an action belongs to the corner however it moves; before, moving along an edge from a corner made it that edge's slider, and a play/pause tap bottom left became the clipboard slider. A corner without an action leaves its square to the edges (the direction of movement picks the edge, as before). Rule test "A corner with an action keeps its touches; an empty one lets the edges have them"; the recorded traces still pass.
- **Keys follow the keyboard layout** (changed 19 Dec 2026, field report): profiles name keys by character, key events carry a key's position. On a German layout the ANSI code for `]` types `+`, so the browser preset's "forward" (`cmd+]`) zoomed in and "back" (`cmd+[`, the ü key) did nothing; `cmd+z` would have been `cmd+y`. `ActionRunner` now looks the character up in the current layout (`KeyboardLayout`, Text Input Sources + `UCKeyTranslate`): plain key, then with shift, then with option; named keys (arrows, F-keys, keypad) and characters the layout can't type keep the ANSI code. The key recorder stores the character the key types. Presets use arrows where they can (browsers: `cmd+left`/`cmd+right`, IntelliJ: `cmd+opt+left`/`cmd+opt+right`), since bracket shortcuts need option on many layouts and not every app accepts them that way.
- **Clicking in a corner** (changed 19 Dec 2026, field report): a finger may rest in a corner and click; every physical click there counts as a tap, so two clicks are a double tap without lifting. Before, a corner touch that rested past a tap was given up ("rested") and its clicks went to the app under the pointer. Now the touch stays the corner's until it lifts or moves more than 3 mm (then the pointer catches up as before); its clicks are dropped and reported by `InputGate.onButtonDown(dropped: true)` → `EdgeRecognizer.cornerClicked`. A click counts the touch's tap, so its lift adds none: a tap-to-click click that arrives before the lift still counts once. Confirmed at the trackpad with the Apple TV app (19 Dec 2026), after a fix in `EdgeEngine.buttonDown`, which had dropped the recognizer's state when a click produced no event yet (the first of a pair). Rule tests "A finger resting in a corner and clicking twice is a double tap", "A tap whose tap-to-click click arrives before its lift counts once", "A resting corner finger that moves off gives the pointer back".
- **Corners with only a double tap** (changed 19 Dec 2026, field log): there the second tap may come up to 1 s after the first lifted (`doubleOnlyWindow`), whatever the double-tap window says; nothing waits on it, since the corner has no single tap. Clicked pairs bottom left came 0.8–1.0 s apart and were missed at 480 ms. Corners with a single tap keep the setting. The cost: two accidental touches of such a corner within a second trigger it. Rule test "A corner with only a double tap waits up to a second …".
- **Double tap and its timer** (fixed 19 Dec 2026, field log): the timer that turns a waiting first tap into a single tap no longer fires while the second tap rests on the pad. With slow taps (300 ms) and a 480 ms window the second tap touched down in time, the timer ran out under the finger, and both became single taps. Rule test "The window running out during the second tap doesn't split the double tap". Play/pause through MediaRemote reached the Apple TV app (single tap bottom right).
- **Tap duration** (changed 19 Dec 2026, field log): a corner tap may rest up to 350 ms (was 200 ms from the spike's 32–64 ms). Double-tapping play/pause while watching a film, the taps rested 98–317 ms and only one pair of six counted; the second tap followed 39 ms after the first lifted, well inside the 250 ms window. Rule test "Slow, deliberate taps still make a double tap".
- **Tap rhythms** (19 Dec 2026, not measured): in a corner with `patterns:`, every touch is a short (≤ 350 ms since 19 Dec 2026, before 200 ms, `.`) or long (≤ 800 ms, `-`) tap; a pause of 400 ms ends the rhythm. `tap`, `double` and `long` become `.`, `..` and `-` there, and `hold` is not available.
- **Glyphs** (19 Dec 2026, experimental): a touch that starts while Fn is held is tapboard's until it lifts (no pointer, no clicks); its path is matched against hand-drawn letter templates, $1-style without rotation search, among only the letters the layout uses. Known catch: with "Press 🌐 key to" set to an action, releasing Fn triggers it; the shortcuts example says to set it to "Do Nothing". *Changed 19 Dec 2026:* the first S drawn by hand was missed. Synthetic narrow S shapes scored under the 0.78 threshold because the matcher kept the square templates' proportions, so letters are now scaled to a unit box per axis; strokes narrower than 0.3 of their length (I) keep their aspect, as in the $1 recognizer's 1D rule. A miss shows the closest letter and its score in the activity list. Not yet confirmed with a recorded S.
- **Suppression:** dropping a claimed touch's events in an event tap is necessary (apps must not get its scroll, gesture or click events) but **does not stop the cursor**: the WindowServer moves it before any tap sees the event, at session and at HID level, and `CGAssociateMouseAndMouseCursorPosition` has no effect for a background app. What works is **warping the cursor back** to where the finger touched down on every dropped move. The touch-down frame always arrives before the touch's first pointer event (median lead 16–40 ms), so tapboard knows in time; the tap adds well under 0.01 ms per event. Hiding the cursor doesn't work from a background app either (round 3).
- **Hold early, decide late** (verified in spike rounds 4–5: double-click and press-drag at the edge work, sliders hold the cursor with ≤ 1 pt drift): claiming on touch-down swallows every click at the edge; claiming after 3 mm lets clicks through but the cursor jumps back once (up to 14 pt) and clicks break when a press crosses the threshold (its `mouseUp` gets dropped). So: from the touch-down in a strip, hold the cursor (warp) but pass clicks; after ≈ 3 mm along the edge with no button down the touch becomes a slider and its events are dropped; a button press makes it a click for good; movement away from the edge releases the hold. Never drop a `mouseUp` whose `mouseDown` passed. Install the movement tap only while holding (from Kinara). **Deviation (19 Dec 2026):** Kinara warps from the main queue, coalesced; in tapboard that let the cursor visibly move with slow slides, so the warp runs inside the movement tap again, as in the spike (self-test: 0 pt drift). The cursor position for the hold is read on the multitouch thread at touch-down, because the main actor stalled up to 100 ms. A finger landing at the very edge is partly off the sensor and its centre moves inwards while the contact widens; "moved away" is measured from where it stopped widening, otherwise slow slides at the edge were released (field log, 19 Dec 2026). To tune: a pointer move that starts in the strip is held 87–214 ms before release, which is noticeable. *Shortened (19 Dec 2026), not yet measured in the field:* (1) a move straight away from the edge (≥ 2 mm away, at least 3 × as far away as along, contact no longer widening for 24 ms) releases without waiting for 3 mm; (2) on that release the cursor **catches up**: the gate sums the movement it swallowed while holding (the events' deltas) and warps the cursor to where it would be, so the pointer move loses no distance, it only starts a little late. Gate self-test with synthetic moves that carry deltas: the cursor stays put during the hold and jumps the full 100 pt on release; whether real trackpad events always carry their deltas needs the field test.

Recognizers are pure state machines over touch frames, so they can be tested with recorded traces (see "Notes for building with Claude Code").

## Profile format (illustrative)

YAML files (parsed with Yams) in `~/Library/Application Support/tapboard/Profiles` (folder selectable, iCloud Drive works), reloaded on change. The keys are settled in v0.2; this shows the shape:

```yaml
name: DaVinci Resolve
match:
  - com.blackmagic-design.DaVinciResolve
extends: default
zones:
  bottom:
    control: jog
    detent: 1          # mm per step (decided in v0.2: the detent is a distance)
    action: { key: { backward: "left", forward: "right" } }
  right:
    control: slider
    action: { key: { up: "cmd+=", down: "cmd+-" } }
  corner.topRight:
    double: { key: "space" }
    long: { shortcut: "Render current timeline" }
```

A split edge names its halves: `lower:` and `upper:` on the side edges, `left:` and `right:` on the top and bottom edges; a half left out is off (20 Dec 2026; versions before that ignore such an edge with a warning):

```yaml
zones:
  right: { lower: volume, upper: off }
  bottom:
    left: clipboard
    right: { control: swipe, forward: nextTrack, backward: previousTrack }
```

An action object may carry a `name` of its own (28 Dec 2026, field report: a toggle's HUD only said "Shell command"). The HUD, the layout and the activity list show it instead of the kind; without one everything stays as before. Built-ins have no name field: their HUD says what happened ("Muted"). JavaScript still decides itself what the HUD shows. The app shows every command of a preset whatever its name says. The presets use it for commands, scripts and keys nothing else names; keys in an app's shortcut list or among the common keys stay unnamed, since those names are translated and a preset's are not. Versions before this skip a named action with a warning:

```yaml
glyphs:
  P: { shell: "~/bin/toggle-pep", name: "Toggle PEP" }
```

The keys as built (19 Dec 2026): `name`, `match` (bundle identifiers), `extends` (`default` = the standard layout, or another profile's name), `zones` and `grid`. An edge zone is a level (`volume`, `brightness`, `keyboardLight`, or `control: slider` with `action: volume`), a `jog` or `slider` with `forward`/`backward` (or `up`/`down`) actions and a `detent` in mm, a `swipe` (optionally `distance`), `midi` with `cc` and `channel`, or `off`. A corner (`corner.topRight`, …) has `tap`, `double`, `long` and `hold` (a key held while the finger rests). An action is a built-in name (`mute`, `playPause`, `nextTrack`, `previousTrack`, `volumeUp`, …) or a one-key object: `key`, `shortcut`, `shell`, `applescript`, `url`, `js`. `grid` is `numpad` or `{ columns, cells: [[action, …], …] }`. *Added 19 Dec 2026:* `match: ["*"]` makes a global profile (all apps, below an app's own profile; quote the `*`); `grid: { pages: [...] }` with `controls: [{ fader: volume | { cc, channel }, at: [column, row], size: [columns, rows] }, { xy: { x: …, y: … }, … }]`; edge controls `clipboard` and `windows`; corner `patterns: { "..-": action }`; top-level `glyphs: { M: action }` (quote `"N"` and `"Y"`); actions `{ jsFile: "name.js" }` (a script next to the profile, read when the profile loads). Mistakes become warnings that disable the one zone or action, shown in the app window's profile header. Note that YAML reads a bare `off`, `no` or `n` as false: quote keys like `"n"`.

## Architecture & tech stack

A single app without a sandbox. All parts run in one process; the logic lives in a Swift package that tests without the app target.

| Component | Choice | Why |
| --- | --- | --- |
| Project | Xcode project via XcodeGen, Swift 6, target macOS 26, built with Xcode 27 (macOS 27 SDK), no sandbox, `LSUIElement` | Same setup as shareparty; Claude Code edits YAML, not `.pbxproj`. *19 Dec 2026:* lowered from macOS 27 to 26 like the sibling apps: it compiles unchanged against the 26 target. Measured only on 27: the private frameworks (multitouch, haptics, DDC, keyboard light, MediaRemote) are old and fail soft, but nobody has run tapboard on 26 yet; MediaRemote for play/pause in the TV app is the likeliest to differ. The permission is called "Accessibility" there (`PermissionName`). |
| Touch input | `MultitouchSupport.framework` (private), loaded with `dlopen` | Only source of raw per-finger frames (position, size, pressure, state) for every trackpad, with device IDs |
| Event suppression | `CGEventTap` (active, session level) plus `CGWarpMouseCursorPosition` | The tap drops the claimed touch's events; only warping back keeps the cursor still (spike) |
| Haptics | Private actuator (`MTActuatorActuate`), `NSHapticFeedbackManager` as fallback | The actuator offers ids 1–6 with different strengths and works per device; the public API is weak, uniform, and needs a finger on the pad (spike) |
| Volume | CoreAudio | Public API |
| Brightness, keyboard light | DisplayServices, CoreBrightness (private) | No public API; external displays need DDC later |
| Media | MediaRemote `MRMediaRemoteSendCommand` (private, looked up at run time), media key events as fallback | The Apple TV app ignored synthesized media key events while F8 worked (field log, 19 Dec 2026); MediaRemote is what Control Center uses |
| Frontmost app | `NSWorkspace` notifications | Profile switching |
| MIDI | CoreMIDI virtual source | Native, no driver |
| Scripting | JavaScriptCore | Built in, no dependency |
| Actions | `Process` (shell, `shortcuts run`), `NSAppleScript`, `NSWorkspace` (URLs), `CGEvent` (keystrokes) | One action model |
| UI | AppKit status item and HUD panels with SwiftUI content, Liquid Glass | Like the sibling apps |
| Profiles | YAML files via Yams | Hand-editable with comments |
| Updates | Sparkle 2 (with the release) | Self-update for the direct download; the second and last third-party dependency |
| Storage | Profiles as files; settings in `UserDefaults` | Readable, shareable, no database needed |
| Presets | Folder `presets/` in the repository with a generated `index.json`, fetched from GitHub (`raw.githubusercontent.com`, `main`) at start; a copy ships in the app | Presets change without a release and the community edits them by pull request; the copy keeps the app useful offline |

### Modules

- `TapboardCore` (pure Swift, no AppKit): touch frame model, zone geometry, recognizers (slider, jog, tap, pattern, glyph), profile model and resolution, action model. Fully covered by unit tests, including recorded touch traces.
- `MultitouchBridge`: the `dlopen` wrapper, device list, hot-plugging, frame callback into `TapboardCore` types. The only place that touches the private framework.
- `InputGate`: the event tap and its claim/release logic.
- `Haptics`, `SystemControls` (volume, brightness, keyboard light, media), `ActionRunner` (keystrokes, Shortcuts, shell, AppleScript, URL, MIDI, JS).
- `App`: status item, HUD, the app window (layouts, profiles, zone dialogs), settings, onboarding, logging via `os.Logger` (one category per module, no touch coordinates in release logs).

## Distribution via Homebrew

Same pipeline as shareparty and sshvault: a cask in the personal tap (`brew install --cask raddatzk/tap/tapboard`).

1. A `v*` tag triggers the `Release` workflow on a macOS runner: tests, then a Release build (arm64).
2. Signing with "Developer ID Application" and the Hardened Runtime; notarization with `notarytool --wait`, then `stapler staple`.
3. The stapled app is zipped and attached to the GitHub release; the cask is rendered from a template and pushed to the tap. Running the workflow by hand is a dry run.

Updates go through `brew upgrade`. Identifiers follow the siblings: bundle ID `me.raddatz.tapboard`, team `MDQY93XVHF`.

*Decided (19 Dec 2026):* also a direct download (the notarized zip, or a DMG, on the GitHub release) for people without Homebrew, with **Sparkle 2** for self-updates: an appcast feed on the release, the zip signed with Sparkle's EdDSA key (the private key a secret in the workflow, the public key in Info.plist), "Check for Updates…" in the menu and an automatic daily check that the user can switch off. The cask says `auto_updates true`, so `brew upgrade` leaves the app alone and Homebrew installs update themselves as well; the cask is still bumped on every release for new installs. Rejected: an updater of our own on the GitHub Releases API, because replacing the app safely (no write access to /Applications, an app run from Downloads, an interrupted swap) is what Sparkle has solved. Built with the release pipeline, last.

*Built (19 Dec 2026), not yet released:* Sparkle 2.11 is linked (`App/Sources/Updater.swift`): "Check for Updates…" in the status menu, Settings → General → Updates (daily check on/off, Check Now), feed `releases/latest/download/appcast.xml`. Without `SUPublicEDKey` (empty until the key exists, `SPARKLE_PUBLIC_KEY` in project.yml) the updater stays off and says so. The release pipeline is the siblings' (`scripts/build-app.sh`, `release-app.sh`, `ci-signing.sh`, `.github/workflows/release.yml`, cask template), extended by `scripts/sign-app.sh` (Sparkle's helpers re-signed inside-out with our identity; library validation refuses frameworks of another team) and the appcast from `generate_appcast`. No provisioning profile: tapboard has no keychain group or App Group. Steps and secrets: docs/RELEASE.md. The Sparkle key exists (keychain account `tapboard`, public key in project.yml).

*App icon (19 Dec 2026):* `App/Resources/tapboard.icon`, an Icon Composer file like shareparty's: a white glass trackpad on an indigo gradient (#8B7BFF → #3D35C8, the disk image's colour), a slider with detents along its right edge and a tap with a ring in the top-left corner — the two gestures tapboard is about. Layers as SVG in `Assets/`; `ASSETCATALOG_COMPILER_APPICON_NAME: tapboard`. Preview `docs/icon.png` (rendered with Icon Composer's `ictool`). v1.0.0 shipped without it.

*Released (19 Dec 2026):* v1.0.0 with a zip (Sparkle, Homebrew) and a disk image for downloading by hand: the app and an Applications link on a background in tapboard's colour with an arrow and a caption, laid out by dmgbuild (a build tool, not an app dependency; it writes the Finder window settings itself, so the image is made on CI) and notarized like the app. `scripts/attach-dmg.sh` and the Disk image workflow add one to a release that is already out.

## Roadmap

### v0.1 – Edge sliders that feel right

- [x] Spike done and reported — [spike/SPIKE.md](../spike/SPIKE.md) (18 Dec 2026); an external Magic Trackpad was not available, so the dedicated-surface questions stay open until v0.3
- [x] `MultitouchBridge` with the built-in trackpad; live finger view (18 Dec 2026: a Touch Viewer window from the menu, to become part of Settings). No hot-plugging yet
- [x] Recognizers for edge slider and corner double-tap, with trace tests (19 Dec 2026; the corner-double-tap trace yields exactly its 8 pairs, no other trace a double tap)
- [x] `InputGate`: claimed touches produce no pointer or scroll movement (19 Dec 2026: self-test 0–1 pt with synthetic moves; field test after the fixes: working)
- [x] Default profile: volume, brightness, keyboard light, media, mute (19 Dec 2026: all in place: sliders on the right, left and top edge, track swipes on the bottom edge, double taps top-right mute and bottom-left play/pause; tried at the trackpad, all working). Only the 10 mm swipe distance may need tuning (1 of 6 swipes fell short)
- [x] Haptic ticks and end stops; HUD (19 Dec 2026: styled after the macOS 27 volume HUD, a glass capsule with 16 thin segments, vertical on the side edges; shown next to the edge or corner in use, not top-right like the system's)
- [x] Onboarding for permissions, practice mode, launch at login (19 Dec 2026: welcome, permission with deep link and live status, practice checklist per active edge and corner with the live view, open at login; shown on first launch and from the menu). Also: "Pause for 1 Hour", a dot on the menu icon while the permission is missing, version in the menu, trackpad hot-plugging through IOKit notifications on `AppleMultitouchDevice` (self-tested by reloading; not yet with a real second trackpad)
- [x] Localization (noted 19 Dec 2026; built the same day, German still to be read through by a native speaker in the app): the app's texts in a String Catalog, English as the source and German first; HUD names, action titles and Activity texts included. Profiles, presets and the scripting API stay English (their keys are a format); preset names and summaries could get translations in the catalog later. Shortcuts are part of it:
  - Key labels as the current layout prints them (`]` is ⌥6 on German), using `KeyboardLayout` for display as well as for posting.
  - Names in the community lists (`_app-shortcuts/`: "Back", "Color page") translatable in the list files, e.g. `name: { en: Back, de: Zurück }`, falling back to English.
  - Apps whose shortcuts depend on their own language or on the layout: a list entry or preset may give per-layout keys; `make presets` warns about keys that need option on common layouts (German, French, Spanish, Nordic) so presets prefer keys that work everywhere, as the browser preset now does.
  - No menu-item titles in presets' AppleScript: they change with the app's language.
  - *Built:* `App/Localizable.xcstrings` (English source, German) kept in step by `scripts/strings.py` / `make strings`, which fails on untranslated or stale texts; texts outside SwiftUI views and in the packages go through `String(localized:)`. Key labels follow the layout through `KeyCombo.layoutLabel`, installed by the app. App-shortcut names take `name: { en: …, de: … }`. `make presets` prints notes for `[`, `]`, `\` and the backtick; the repo's presets have none (test). Per-layout keys in presets are not built: resolving characters on the layout covers the cases seen so far. Profile warnings (YAML problems) and log texts stay English.
- [x] Release pipeline and cask (decided 19 Dec 2026: last, once everything else in v0.1 is done), with the direct download and Sparkle updates (see "Distribution via Homebrew"); released as v1.0.0 on 19 Dec 2026
- [ ] **Done when:** after a full working day there are no false triggers noticed, and volume and brightness can be set blindly to a chosen step

### v0.2 – App-aware profiles and buttons

- [x] Profile files, folder watching, frontmost-app switching, `extends` (19 Dec 2026, module `Profiles`, Yams 6.4; a Profiles tab in Settings lists profiles, their apps and warnings)
- [x] Action model: keystrokes, Shortcuts, shell, AppleScript, URL (module `ActionRunner`; commands run as processes: `shortcuts run`, `zsh -c`, `osascript -e`)
- [x] Corners: single / double / long tap (12 slots), plus `hold`: a key held while the finger rests (push-to-talk). A single tap in a corner that also has a double tap fires once the double-tap window has passed
- [x] Presets: DaVinci Resolve, Final Cut Pro, Keynote/PowerPoint, browsers, Zoom and Teams (push-to-talk), Figma, IntelliJ, Xcode; "Add Presets" copies them into the folder. Key choices for Teams push-to-talk and the Keynote black screen are untested
- [x] Community preset catalog (19 Dec 2026): presets moved out of the code into `presets/<id>/` folders (the examples joined them), with `index.json` written by `make presets` (`tapboard-presets`, checked by a test). The app fetches the catalog from GitHub at start (Settings → General, on by default), verifies each file's SHA-256, keeps it in Application Support and falls back per preset to the copy in the app. The gallery groups presets (on this Mac, other apps, extras), shows Update when the catalog has a newer version than the one added (warning if the profile was changed), and shows every command before a preset that runs code is added. How to contribute: [presets/README.md](../presets/README.md). The repository URL `raddatzk/tapboard` in `TapboardPresetsURL` (project.yml) is assumed until the repository is public
- [x] Presets as a layer (19 Dec 2026, decision): adding a preset switches it on instead of copying it, so it follows the catalog (or is held at one version: "Hold This Version", kept in Application Support). Changing a zone writes a profile with `extends: preset:<id>` holding only the changed zones; the sidebar shows it as "Preset + your changes", "Use Preset" leaves a zone to the preset again. When an update (or moving a held preset to the newest) changes a zone the profile sets, the profile page lists it with the old and new value and "Use the Preset's" / "Keep Mine". A profile of one's own for the same app is offered "Build Mine on It" (its zones stay, unset ones come from the preset). Copies from before are turned once into a switched-on preset plus a profile with only the zones that differ (the copy goes to the Trash). Profiles in the folder win over a switched-on preset for the same app; a profile that builds on a preset that is off falls back to Standard and says so. Undo doesn't cover the first change to a preset (it makes the new profile)
- [x] Community lists in the catalog (19 Dec 2026): the keys suggested per app in the action library (`presets/_app-shortcuts/<app>.yaml`, before in `ActionLibrary.swift`) and the trackpad tools that conflict (`presets/_conflicts/tools.yaml`, before in `Conflicts.swift`) are files next to the presets, checked by `make presets`, hashed in `index.json` and fetched and verified like the presets; each file falls back to the copy in the app. Zoom and Teams got a list each (before one shared list)
- [x] Zone editor (19 Dec 2026: a drawing of the pad; click a zone for its dialog, drag to set edge width and corner size; since the redesign in the app window, with every kind of zone and action, letters and the second trackpad's pages; see "Settings and zone editor")
- [ ] **Done when:** an edit session in Resolve runs with the jog edge and corner buttons, and a meeting runs with push-to-talk

### v0.3 – Dedicated surface

- [ ] Second Magic Trackpad detected; role "dedicated" stops it moving the pointer, the built-in pad is unaffected. *Spike:* seizing the HID device also stops its multitouch frames (built-in pad), so the plan is per-device warping: every touch on the dedicated pad is claimed and the cursor warped back. Verify on a real Magic Trackpad first, including both pads touched at once.
- [x] Grid layouts with pages, XY pads, faders (19 Dec 2026: a trackpad can be set to "dedicated" in Settings → General; it then never moves the pointer and becomes a grid of buttons with rollover, palm rejection and key repeat; default the 4 × 5 numpad with keypad key codes, or `grid:` in a profile. Pages by a two-finger sideways swipe, faders and XY pads as `controls:`. Tested with rule tests only, not on a real Magic Trackpad)
- [x] Overlay showing the current layout (19 Dec 2026: on a dedicated pad while touching; "Show Layout" in the menu for the shared pad; checked as offscreen renders, `--selftest-render`)
- [ ] **Done when:** an external trackpad replaces a Stream Deck for a day: 6+ buttons and 2 faders, per app

### v0.4 – MIDI, patterns, glyphs

- [ ] Virtual MIDI source; faders, XY, pressure as aftertouch (19 Dec 2026: the source "tapboard" exists from launch; `control: midi` with `cc:` and `channel:` turns an edge into a fader with 32 haptic detents, sending 0–127; a loopback test receives it. Grid faders and XY pads send CCs too. Aftertouch stays open: the spike found no force signal, and contact size is too weak a proxy to ship as "pressure")
- [x] Tap rhythms and Fn-glyphs as triggers (19 Dec 2026: corner `patterns:`; `glyphs:` A–Z, experimental; see "Touch recognition". Both only rule-tested: the timings and templates need a session at the trackpad)
- [ ] **Done when:** a fader on the dedicated surface is MIDI-learned in Logic or Ableton and controls a parameter with detents

### v0.5 – Platform

- [x] Scripted actions (JavaScriptCore API for zones, values, haptics, HUD) (19 Dec 2026: `{ js: … }` and `{ jsFile: … }` actions; API in "Scriptable platform". **Deviation:** the 0.5 s time limit uses `JSContextGroupSetExecutionTimeLimit`, private JavaScriptCore API looked up with `dlsym`; without it scripts run unlimited, and the controls self-test reports which)
- [x] History scrubbing: undo, clipboard, windows (undo as `control: jog` with `cmd+z` / `cmd+shift+z`; `clipboard` and `windows` edges; no live window preview, no spaces)
- [x] Preset import/export; Home Assistant and Shortcuts examples (19 Dec 2026: Import… and drop in the app window's sidebar, Export… in a profile's menu, `match: ["*"]` for presets that apply everywhere, [presets/](../presets/))
- [x] Accessibility options (19 Dec 2026: VoiceOver announcements, wider zones and longer timings in Tuning)
- [ ] **Done when:** a preset written as files by someone else can be dropped in and works without editing code

### Later

- An iPad or iPhone as a wireless surface (same profile format, touch frames over the network).
- A preset gallery.
- DDC brightness for external displays. *Done early (19 Dec 2026):* the brightness slider drives the display the pointer is on; external displays through DDC/CI (VCP 0x10) with the private `IOAVService` calls, as MonitorControl and m1ddc do. Read and a same-value write checked on a Samsung C34J79x; a real slide on it is untested. All external displays get the same level (matching a DDC service to a screen needs EDID parsing).

## Open questions & risks

The biggest risk is the private framework and the event pipeline: if touches can't be claimed cleanly and without lag, nothing else matters.

| Risk | What can happen | Mitigation |
| --- | --- | --- |
| Private `MultitouchSupport` | Symbols change or disappear with a macOS update | Isolated in `MultitouchBridge`; tested on each 27.x; the other edge-slider apps depend on it too |
| Claiming touches | Pointer jitters at the edge, or events must be held back and introduce lag | *Spike:* no lag (frames come first, tap cost < 0.01 ms); the cursor only stays still with warping. "Hold early, decide late" verified; open: the release delay for pointer moves that start in the strip |
| False triggers | Palm, typing, scrolling near the edge trigger actions | Defaults from traces (12 mm strips, palm filter, 30 ms multi-finger window); trace-based tests; typing guard |
| Per-device suppression | Pointer events of two trackpads arrive merged, so the dedicated pad can't be silenced alone | *Spike:* seize stops the frames too, so it's out; per-device warping instead (frames tell the device). Needs a Magic Trackpad to verify |
| Permissions on macOS 27 | Names and dialogs changed | *Spike:* frames need none; the event tap needs only "Device Control and Data Access" ("Gerätesteuerung und Datenzugriff"), and the grant survives rebuilds when signed with a team identity. Onboarding with deep links |
| Haptics | The public API is limited, external pads may behave differently | *Spike:* private actuator ids 1–6 work with different strengths; public API weak and uniform. Actuator arguments and external pads untested |
| Force click | The force sensors are not in the multitouch frames; pressure events didn't reach the session tap | *Spike:* no usable signal yet; a force-click trigger waits for another source |
| Brightness / keyboard light | Private APIs change; external displays unsupported | Isolated in `SystemControls`; DDC through `IOAVService` (19 Dec 2026) |
| Media control | MediaRemote not usable by third parties | `MRMediaRemoteSendCommand` first (19 Dec 2026, works with the Apple TV app), media key events when it is missing or refuses |
| CPU and battery | Frame callbacks arrive at high rate | Keep the callback cheap; recognizers allocation-free; measure. *Measured 19 Dec 2026:* edge recognizer 0.15 µs and grid recognizer 0.3 µs per frame (release build, `CostTests`), against 8 ms between frames; the idle app used 0.01 s of CPU in 60 s. A full session at the trackpad (frames, warps, HUD) is not measured yet |
| Other tools | BetterTouchTool, Brink and others fight over the same events | Detect and warn in onboarding (19 Dec 2026: running apps matched by name and bundle id, warning in onboarding and Settings → General) |

### Still to decide

- [x] Name: **tapboard** is final (18 Dec 2026).
- [x] Minimum macOS: **27** (18 Dec 2026). Unlike shareparty, no fallback to 26.
- [x] Profile format: **YAML** via Yams (18 Dec 2026). Profiles are read, commented and shared by hand, which is worth one dependency. Known trade-off: when the zone editor saves a profile, comments in it are lost; the editor says so before saving a file that has comments.
- [x] Scripting: **JavaScript via JavaScriptCore** (18 Dec 2026). Built into macOS, no dependency, easy to bridge to Swift, and known by more preset authors than Lua.
- [x] License: **MIT**, open source like pilcrow, sshvault and shareparty (`LICENSE` in the repo).
- [x] Default edge width and timing values from the spike traces (18 Dec 2026): edge strips ≈ 12 mm, palm filter at a major axis > 12 mm, 30 ms multi-finger window, claim after ≈ 3 mm along the edge, double tap within 250 ms. See "Touch recognition".
- [x] Haptic ids for tick and end stop (18 Dec 2026, spike round 3): **tick id 4, end stop id 1**, distinguishable and strong enough. A strength setting via the actuator's second argument: blind-checked, values ≥ 2 are stronger.

## Notes for building with Claude Code

Start with a spike against the risks, stop, and report. Only then build the scaffold.

1. **Spike first.** A command-line tool or minimal app that on macOS 27.x:
   - lists all trackpads and prints multitouch frames from the built-in and an external one;
   - suppresses pointer and scroll for touches that start in the right edge, and measures the added latency;
   - plays haptic ticks with the public API and, if needed, the actuator API, on both pads;
   - checks whether one trackpad's pointer can be silenced while the other keeps working;
   - records which permissions are actually requested.
   Results go into `spike/SPIKE.md`, plus a few recorded touch traces as JSON.
2. **Generate the project from text** with XcodeGen (`project.yml`), builds via `xcodebuild`.
3. **Core as a local Swift package:** `TapboardCore` runs and tests with `swift test`, without the app target. Recognizers are tested by replaying recorded traces (real gestures and real false positives).
4. **Write down conventions** in a `CLAUDE.md`: Swift 6 with strict concurrency, `@Observable` for UI state, Swift Testing, project language English, feature branches and pull requests into `main`, tests first.
5. **Stop after each phase**, report briefly and wait for an OK. Don't assume what the spike can measure; verify on the real macOS version rather than implementing from memory.
6. **Hand over this concept.** The roadmap checklists are the task list; record deviations here.
