# tapboard – UI/UX Concept

19 Dec 2026 · Kevin Raddatz

A refresh of everything tapboard shows on the Mac: the menu bar, the app window, the dialogs, the HUD and overlay, onboarding and Settings. It builds on [CONCEPT.md](CONCEPT.md) ("UX", "Settings and zone editor") and on the app window as built on 19 Dec 2026. Refreshes 1–3 were built on 19 Dec 2026 (see the roadmap for what is in and what is left); checked with `--selftest-render` images, not yet by hand in the running app.

## Goal

**Problem:** the app window works and covers everything a profile can say, but it looks and feels like a settings form with a drawing on top:

- The trackpad drawing is a flat diagram of dashed rectangles. It doesn't look like the thing under your fingers, and it says little about what a zone does (an icon and a number for a corner).
- Every zone opens a modal sheet. To compare two corners, or try a change, you open, close and open again.
- Picking an action means a type picker plus fields. There is no way to browse what is possible ("what can a corner do?").
- tapboard gives no answer to "what did it just do, and why?", the most common question when a gesture misfires.
- The menu bar menu is a plain list; the most-used actions (pause, which profile) are text.
- Onboarding, presets and the second trackpad each have their own idea of how a trackpad is drawn.

**Idea:** make the **trackpad itself the interface** on screen as well: one realistic, live trackpad that is used everywhere (window, onboarding, menu bar, overlay), zones that show what they do at a glance, an **inspector** beside it instead of modal sheets, an **action library** to browse, and an **activity timeline** that explains every decision.

### Principles

- **The pad is the page.** The trackpad drawing is the main element of the window, large, at real proportions, and the same everywhere.
- **Show, then edit.** Everything is readable without opening anything; editing happens beside it, never on top of it.
- **Live.** Fingers, zones lighting up, values moving: the window mirrors the real pad while it is open.
- **Explain decisions.** Every claim, release, ignored touch and action can be looked up in plain words.
- **macOS 27 native.** Liquid Glass materials, SF Symbols, standard controls, sidebar + inspector layout like Finder, Shortcuts and Xcode. No custom chrome where a system control exists.
- **Quiet.** The app window is a place you visit to set things up; the HUD and overlay are the everyday UI and must stay small and fast.

### Non-goals

- No theme engine or custom colours beyond the system accent colour.
- No free-form zones (rectangles anywhere); zones stay edges, corners and the grid (CONCEPT.md "Settings and zone editor").
- No iOS-style onboarding carousel with marketing text.

## Ideas

Each idea has a size: **S** (an afternoon), **M** (a day or two), **L** (several days).

### 1. Trackpad canvas

The drawing in the app window, onboarding and "Show Layout".

- **Realistic pad (M).** A rounded rectangle with the trackpad's real corner radius, a subtle glass surface (Liquid Glass material over a dark or light base, depending on appearance) and an inner shadow, at the real aspect ratio of the built-in trackpad (or the selected one, see 1.6). The dashed rectangles go; zones become soft tinted bands along the border.
- **Zone tiles (M).** Each edge shows its control as a small "instrument": a level edge shows a thin slider with the current value (live, from `values`), a stepper shows detent ticks, a swipe shows two arrows with the action names, MIDI shows "CC 7", history shows a stack icon. Each corner shows up to four small glyphs for tap, double, long and hold (e.g. `●`, `●●`, `▬`, `⇩`) with the action's symbol next to each; rhythms show their pattern.
- **Hover and selection (S).** Hovering a zone raises it slightly and shows a tooltip with the full description; the selected zone gets the accent colour and its inspector opens (see 2).
- **Live mirror (S, mostly there).** Fingers as soft glowing dots; a zone **flashes** when it claims a touch and when its action fires, and a level edge's slider moves with the finger. This makes testing a change immediate: change, touch, see.
- **Inherited zones (S).** In a profile, zones that come from Standard are drawn faded with a small "Standard" badge on hover, and a one-click "Override" in the inspector.
- **Pad switcher (S).** Above the canvas: a segmented control of the connected trackpads (built-in, Magic Trackpad 1, 2), each with its role. Selecting a dedicated pad shows its grid instead of edges and corners. This replaces the "Trackpad / Second Trackpad" split and puts the role choice (now in Settings → General) where the pad is.
- **Resize handles (S).** The edge width and corner size handles become visible grips on hover only, with a live mm label while dragging.

### 2. Inspector instead of sheets

- **Right-hand inspector (M).** Selecting a zone opens it in an inspector column (`.inspector()` in SwiftUI), like Xcode's attributes inspector. Changes apply at once (with undo, see 2.3); there is no Done/Cancel. The canvas stays visible, so the live mirror shows the result while editing.
- **Inspector content.** A header with the zone's name and a one-line summary; then the same sections the sheets have today (control, actions, detent, rhythms), but compact: action rows as "symbol · name · chevron" that expand in place.
- **Undo (S).** Every change goes through the window's `UndoManager` (⌘Z / ⇧⌘Z), including profile file writes; this replaces Cancel and makes experimenting safe.
- **Copy and paste zones (S).** ⌘C/⌘V on a selected zone copies it to another zone or another profile; "Reset to Standard" in a profile.

### 3. Action library

- **Browse instead of pick (M).** Choosing an action opens a popover with a search field and categories, like the Shortcuts app's action list:
  - *System:* volume, brightness, keyboard light, mute, media keys
  - *Keys:* record a key; common ones as chips (undo, redo, copy, paste, save, zoom, tab switch, ⌃↑ Mission Control …)
  - *Apps & URLs:* open an app (with the installed apps and their icons), a URL, a file or folder
  - *Shortcuts:* the user's shortcuts with their icons and colours (from `shortcuts list --show-identifiers`, icons where available)
  - *Scripts:* shell, AppleScript, JavaScript, with templates ("Toggle Dark Mode", "Home Assistant light", "Pomodoro")
  - *tapboard:* pause, show layout, switch profile, next/previous page on the second trackpad (new built-ins)
- **Recent and suggested (S).** The top of the library shows the actions used recently and, in a profile, suggestions for the app (e.g. Resolve: J/K/L, mark in/out, blade).
- **Readable names (S).** Actions get an optional `title:` in profiles, so a button says "Blade" instead of "⌘B"; the library fills it in for templates and app menu items.
- **App menu items (L).** For the frontmost app, list its menu items through the accessibility API and offer them as actions with their shortcut, so "Mark In" can be picked by name instead of remembering `i`.

### 4. Activity timeline

- **"What just happened" (M).** A list of the last ~100 decisions, newest first, in plain words: "Right edge: volume 40 % → 65 %", "Top left corner: tap ignored — typed 120 ms before (typing guard)", "Bottom edge: released, moved away from the edge", "Palm ignored (12 mm wide)", "Profile → DaVinci Resolve". The recognizer already reports these as `recentEvents`; the timeline gives them words and icons.
- **Where (S).** In the app window as a toggleable bottom panel under the canvas, and in Settings → Diagnostics (replacing the raw event list).
- **"That was wrong" (M).** Each entry has a button that explains which setting decided it and offers the fix: a missed slider → "start closer to the edge, or widen edges to 14 mm"; an unwanted corner tap → "turn on the typing guard" or "use a double tap here". This turns the field tests in the roadmap into something anyone can do.

### 5. Menu bar

- **Popover instead of a menu (M).** Clicking the icon opens a small glass popover:
  - a mini trackpad with the current layout (the canvas from 1, read-only, live);
  - the active profile with the app's icon and a menu to switch or open it;
  - big toggles: **On**, **Pause** (with 15 min / 1 h / until tomorrow), **HUD**;
  - "Open tapboard", "Settings", "Quit" at the bottom.
  Right-click keeps today's plain menu for speed.
- **Icon states (S).** The icon reflects the state at a glance: normal, paused (outlined), needs permission (dot, as today), excluded app in front (slashed), a profile active (small filled corner).
- **Global shortcut (S).** One configurable hotkey to pause/resume, shown in the popover.

### 6. Profiles and presets

- **Preset gallery (M).** "Add the Bundled Presets" becomes a gallery sheet: one card per preset with the app's icon, a mini trackpad preview and a one-line description; "Add" per card, "Installed" once it is there. The examples from `examples/` join the gallery.
- **Sidebar groups (S).** Profiles grouped into "All apps" (global ones), "Apps" (with icons), and "Building blocks" (no `match`, used through `extends`); a search field when there are more than ~8.
- **Running apps first (S).** "New Profile for an App" opens a list of running and recently used apps with icons, plus "Other…" for the file picker.
- **Profile health (S).** Warnings as a yellow badge in the sidebar and a banner in the profile with "Fix" where the app can fix it (unknown key → remove; missing script → choose file).

### 7. Second trackpad (grid editor)

- **Direct manipulation (M).** Drag a control's edge to resize it, drag a button to swap it with another, drag an action from the library onto a cell.
- **Live values (S).** Faders and XY pads show their live value while the real pad is touched, like the overlay does.
- **Page strip (S).** Pages as thumbnails in a strip below the grid (like Keynote's slide navigator), reorderable by drag; the two-finger swipe on the real pad moves the selection.
- **Templates (S).** Numpad, mixer (4 faders), media, colour grading (3 XY pads for lift/gamma/gain as MIDI), stream deck style 4 × 3.

### 8. Letters

- **See the shapes (S).** Each letter row shows the template as a small stroke drawing with a start dot and direction arrow, so it is clear how to draw it.
- **Practice pad (M).** A canvas where drawing with Fn held shows the recognized letter and its score, live; helps both the user and the template tuning in the roadmap.

### 9. HUD and overlay

- **One visual language (S).** HUD, list HUD and overlay use the same glass material, corner radius and symbol weights as the canvas; level HUDs show the step ticks as small notches.
- **Corner HUD with gesture (S).** A corner action's HUD shows which gesture fired it ("●● Mute"), so a wrong gesture is noticed at once.
- **Overlay with the real pad (S).** The shared-layout overlay ("Show Layout") uses the realistic canvas from 1, so the overlay, the window and onboarding look the same.
- **Position (S).** HUD position follows the screen with the pointer (it already does) and avoids the Dock and the notch.

### 10. Onboarding

- **Shorter, more hands-on (M).** Three steps instead of four: *Permission* (one screen, with the live status), *Try it* (the realistic canvas, each zone lights up and ticks off when used, with a hint text next to the zone that still needs trying), *Make it yours* (pick 2–3 presets from the gallery for the installed apps it finds: Resolve, Zoom, Keynote …, open at login).
- **Re-run any time (S).** "Welcome & Practice" stays in the menu; the practice step is also reachable from the app window's empty state.

### 11. Settings

- **Slimmer (S).** With pad roles in the canvas (1.6) and the timeline in the window (4), Settings becomes: General (login, HUD, haptics, excluded apps, clipboard, accessibility), Tuning, MIDI & Scripts, Diagnostics.
- **Tuning with feedback (M).** Each tuning slider shows a small live illustration: edge width draws the strip on a mini pad, the double-tap window plays a two-dot timing animation, the typing guard shows a timeline. "Try it" captures the next real gesture and shows where it fell relative to the threshold (e.g. "your double tap: 180 ms, window 250 ms").

### 12. Small things

- Empty states with a clear next step (no profiles → gallery; no dedicated pad → how to connect one).
- Keyboard: arrow keys move the selection between zones on the canvas, Return opens the inspector, Delete sets a zone to off (or back to Standard in a profile).
- The window remembers the selected layout and part between launches.
- Drag a `.yaml` onto the Dock icon (while the window is open) to import it.
- Accessibility: every zone on the canvas is its own accessibility element with label and value, so the zone list under the drawing can go.

## Layout of the app window

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ ● ● ●   tapboard            [Built-in ▾ | Magic Trackpad]       [⏸] [⚙]    │
├───────────────┬──────────────────────────────────────────┬───────────────────┤
│ LAYOUT        │  Standard                                 │ Top left corner   │
│ ◉ Standard    │  Used in every app                        │ Double tap: Mute  │
│               │                                           │───────────────────│
│ ALL APPS      │  ╭─────────────────────────────────────╮  │ Tap        ＋     │
│ ▢ Pomodoro    │  │ ●● 🔇   Keyboard light ▁▃▅▇      ⇩ │  │ Double tap        │
│               │  │                                     │  │  🔇 Mute      ›   │
│ APPS          │  │ B                                 V │  │ Long press  ＋    │
│ 🎬 Resolve ●  │  │ r          ·  ·                   o │  │ Hold a key  ＋    │
│ 🎤 Zoom       │  │ i            (fingers)            l │  │───────────────────│
│ 🧭 Safari     │  │ g                                 . │  │ Rhythms           │
│               │  │                                     │  │  ＋ Add rhythm    │
│ BUILDING      │  │ ▶︎❙❙   ⏮ Swipe: tracks ⏭           │  │                   │
│ BLOCKS        │  ╰─────────────────────────────────────╯  │                   │
│ ▢ Editing     │  Trackpad · Letters · Activity             │                   │
├───────────────┤  ───────────────────────────────────────  │                   │
│ ＋  ⌂ folder  │  10:42 Right edge  Volume 40 % → 65 %      │                   │
│               │  10:41 Top left   tap ignored (typing)  ?  │                   │
└───────────────┴──────────────────────────────────────────┴───────────────────┘
```

## Roadmap

### Refresh 1 – The pad is the page

- [x] Realistic canvas with zone tiles and live values (1.1, 1.2, 1.4) — `TrackpadView`, one view for the window (edit), menu bar, overlay and gallery (live) and onboarding (practice). Edges show symbol, name and a track (live level with 16 steps, detent ticks, swipe arrows with both actions); corners show a marker per gesture (● tap, ●● double, ▬ long, ⇩ hold, ♪ rhythms) with the action's symbol; zones flash when they fire; very small pads show symbols only.
- [x] Inspector instead of sheets, with undo (2.1–2.3) — changes apply at once; ⌘Z/⇧⌘Z through the window's undo manager, changes to one zone within 1.5 s are one step; Delete sets the selected zone to off (Standard) or back to Standard (profile). Copy and paste of zones (2.4) is not built.
- [x] Pad switcher; roles move from Settings to the canvas (1.6) — segmented Trackpad / Magic Trackpad / Control Desk / Letters above the canvas, and a Roles menu for external pads; the Trackpads section left Settings → General.
- [x] Hover, selection and inherited-zone styling (1.3, 1.5) — grips and a live mm label while resizing; inherited zones faded and dashed.

**Done when:** every zone can be read and changed without a modal sheet, and touching the real pad shows up on the canvas.

### Refresh 2 – Explain and suggest

- [x] Activity timeline in the window and in Diagnostics (4.1, 4.2) — the last 100 decisions in memory (edge gestures with their result, corner gestures, typing guard, releases, letters, control desk presses, profile switches, excluded apps); touches that were let go are hidden unless asked for; ◎ selects the zone.
- [x] "That was wrong" with suggested fixes (4.3) — "?" explains and offers one change: narrower or wider edges, a shorter double-tap window, a longer long press, a shorter typing guard, or moving a corner's tap to a double tap.
- [x] Action library with search, categories and recents (3.1, 3.2) — a popover from every action button: suggested keys for the profile's app (Resolve, Final Cut, Keynote, browsers, Zoom, Teams), recent actions (kept as YAML in the user defaults), system actions, ~40 named keys, the user's shortcuts, script templates, installed apps. New tapboard built-ins (pause, show layout, switch page) are not built.
- [ ] Action titles in profiles (3.3) — partly: common keys and apps get names ("Undo", "Blade" from the library, the app's name for an app); a `title:` key in profiles is not built.

**Done when:** a misfired gesture can be explained and fixed from the window without reading logs.

### Refresh 3 – Everyday surfaces

- [x] Menu bar popover and icon states (5.1, 5.2), global pause shortcut (5.3) — left click: popover with on/off, the live trackpad, the profile in use, tiles for pause (an hour; other durations on right-click), HUD and haptics; right click: the plain menu. Icon (the app icon in one colour, `MenuBarIcon`) filled while on, outlined while off or paused, slashed while an excluded app is in front, dot for the permission. The shortcut (Settings → General) is a Carbon hot key, no permission needed; it pauses for an hour or resumes.
- [ ] HUD and overlay in the canvas's visual language (9) — partly: "Show Layout" draws the live canvas in the overlay, corner HUDs show the gesture marker ("●● Mute"); the level HUD's notches and the Dock/notch avoidance are not built.
- [x] Preset gallery and sidebar groups (6.1, 6.2, 6.3) — cards with icon, a small live trackpad, the preset's first comment line and Add; sidebar groups All Apps / Apps / Building Blocks / Unreadable; "New Profile for an App" lists running apps first. Since then the gallery reads the community catalog (`presets/`, fetched from GitHub; see CONCEPT.md "Roadmap"), which includes the former examples, grouped into On This Mac / Other Apps / For Every App. *Restyled 19 Dec 2026:* cards in the colour of the app's icon with the small trackpad on it (the preset's own zones strong, inherited ones faint), the icon, an Add / Added / Build Mine on It capsule, badges for Runs code, Held and Update, and the first zones it changes in words ("Right edge · Steps: Zoom Out ↔ Zoom In", keys named from the app shortcut lists); search and filters (All, On This Mac, Added, For Every App) in the header; a click opens the preset with a large trackpad, every zone it changes, the code it runs and a link to its folder on GitHub. Presets for every app get an indigo tile with a symbol. The summary is the first sentence of the preset's top comment. Search (gallery and the app window's sidebar) finds every word of the query in the name, the apps, the zones in words and the actions as written, so "undo", "zoom in" or "mail" find what uses them.
- [x] Onboarding in three steps with presets (10) — Permission, Try it (the practice canvas ticks zones off and says what to try next), Make it yours (presets for installed apps, ticked by default, and open at login).

**Done when:** the menu bar, HUD, overlay and onboarding look like one app.

### Later

- [ ] Grid editor with drag and drop, page strip, templates (7)
- [ ] Letter shapes and practice pad (8)
- [ ] Tuning sliders with live illustrations and "Try it" (11.2)
- [ ] App menu items as actions (3.4)

## Still to decide

- [ ] Inspector or popover for zones: the inspector keeps the canvas visible but needs a wide window (≈ 1100 pt); a popover anchored at the zone is lighter but hides part of the pad.
- [ ] Should the pad switcher replace the role setting entirely (a pad's role chosen on the canvas), or only select which pad to show?
- [ ] Menu bar: popover by default with the menu on right-click, or the other way round?
- [ ] How much of the activity timeline to keep: in memory only (like the clipboard history), never written to disk, and no touch coordinates in it (CLAUDE.md logging rule).
- [ ] Action titles: a `title:` key on every action in profiles, or a separate `labels:` map per zone?

## Notes for building

- Build the canvas as one reusable SwiftUI view (`TrackpadView`) with modes: edit (window), read-only live (menu bar, overlay), practice (onboarding). Today's `ZoneEditor`, `TrackpadCanvas` (touch viewer) and `SharedOverlay` merge into it.
- Check every step with `--selftest-render` and add the new views to it; glass doesn't render offscreen, so also look at the real window once per step.
- The activity timeline needs the recognizer's reasons as data, not strings: an enum of decisions in `TapboardCore` with a test per reason, then words in the app.
