# tapboard

Menu bar app for macOS 26 and later (built with Xcode 27) that turns the trackpad into a control surface: edges become sliders with haptic detents, corners become buttons, a second Magic Trackpad becomes a control desk.

**Vision, features, architecture, roadmap and decisions are in [docs/CONCEPT.md](docs/CONCEPT.md). The UI refresh is planned in [docs/UX.md](docs/UX.md). Read it before every change; record deviations from the concept there.** The roadmap checklists in it are the task list. Measured facts about the trackpad, the pointer and haptics are in [spike/SPIKE.md](spike/SPIKE.md): verify against it rather than implementing from memory.

**Project language is English: code, comments, UI texts, logs, docs and commit messages.**

## Status

19 Dec 2026: v0.1 is complete except the release; v0.2–v0.5 are built except aftertouch, and DDC for external displays is in. Much of it is only rule-tested: the roadmap in CONCEPT.md says what still needs a person at the trackpad (release delay, typing guard, rhythms, glyphs, a real second Magic Trackpad, a DAW, Resolve and meeting sessions).


Scaffold for v0.1 in place (18 Dec 2026). `TapboardCore` has the touch model, millimetre geometry, a width-based palm filter, the `EdgeRecognizer` ("hold early, decide late") and a `RelativeSlider`; its tests run against the 11 traces recorded in the spike. `MultitouchBridge`, `Haptics` and `InputGate` carry over what the spike proved. The recognizer also reports corner double taps; `SwipeTrigger` turns a bottom-edge slide into one previous/next. `SystemControls` drives volume, mute, brightness, keyboard light and media keys. `TapboardCore` also holds `Action`/`KeyCombo`, `Layout` (`EdgeZone`, `CornerZone`), `Stepper`, `Grid` and `GridRecognizer`. The app wires them in `EdgeEngine`: right edge volume, left brightness, top keyboard light, bottom edge track swipes, double tap top-right mute and bottom-left play/pause, all with haptics; `InputGate` swallows tap-to-click clicks of corner touches. A Liquid Glass HUD (`HUD.swift`) shows levels next to the edge and action names in the corner. Settings (`SettingsWindow.swift`, ⌘, in the menu) has four tabs: General (open at login via `SMAppService`, haptics, HUD), Layout (what each edge and corner does), Tuning (edge width, slider travel, swipe distance, double-tap window) and Trackpad (the live touch view). `TapboardCore.Settings` is the model, saved as JSON in the user defaults by `SettingsStore`; every change rebuilds the recognizers. Not done yet: onboarding beyond the permission menu item, practice mode, device hot-plugging, release pipeline.

## Layout

- `project.yml` – XcodeGen project: the `tapboard` app target (AppKit status item, SwiftUI windows, `LSUIElement`, no sandbox). Run `make generate` after editing it; `tapboard.xcodeproj` and `App/Info.plist` are not in git.
- `Packages/Tapboard/` – one local Swift package:
  - `TapboardCore` – pure Swift, no AppKit: `Touch`/`TouchFrame`, `Surface`/`Edge` (all distances in mm), `PalmFilter`, `EdgeRecognizer` (sliders, corner taps, double taps, long presses, tap rhythms), `RelativeSlider`, `SwipeTrigger`, `Stepper`, `Layout` (zones, split edges, grid pages, glyphs), `Grid`/`GridControl`/`GridRecognizer` (buttons, faders, XY pads, page swipes), `Glyphs` (letter matcher), `Action`/`KeyCombo`, `Settings` (layout and tuning, forgiving JSON decoding). Fully unit-tested, including a cost-per-frame test.
  - `CMultitouch` – C shim that `dlopen`s the private `MultitouchSupport.framework` and declares `MTTouch` with a guaranteed layout (copied from the spike).
  - `MultitouchBridge` – trackpad list and frame delivery as `TouchFrame`s. The only Swift code that calls the private framework, together with `Haptics`.
  - `Haptics` – the Force Touch actuator (`MTActuatorActuate`): tick id 4, end stop id 1, strength via the second argument.
  - `SystemControls` – `LevelControl`s: volume (CoreAudio), brightness of the display under the pointer (built-in: private DisplayServices; external: DDC/CI through private `IOAVService`, `DDC`), keyboard light (private CoreBrightness `KeyboardBrightnessClient`); mute toggle; `MediaKey` posts play/pause, next, previous as system-defined events. Fail soft: unavailable controls read `nil`.
  - `Profiles` – YAML profiles (Yams): `Profile` parser with warnings and writer (`Profile.yaml`), `ProfileLibrary` (folder, matching, `extends`, switched-on presets as a layer: `extends: preset:<id>`), `PresetIndex` (the catalog format, built from `presets/` and checked), `AppShortcuts` and `ConflictList` (the lists in `presets/_app-shortcuts/` and `presets/_conflicts/`).
  - `ActionRunner` – performs `Action`s: built-ins via `SystemControls`, key events, `shortcuts`/`zsh`/`osascript` processes, URLs; `{ js: }` goes to `scriptHandler`.
  - `MIDIOut` – the virtual CoreMIDI source "tapboard", control changes as MIDI 1.0 UMP.
  - `Scripting` – `ScriptEngine` on JavaScriptCore with the `tapboard` API, behind the `ScriptHost` protocol; a 0.5 s time limit per run (private `JSContextGroupSetExecutionTimeLimit`, looked up with `dlsym`).
  - `InputGate` – the active event tap and cursor hold: drops a claimed touch's events, warps the cursor back right inside the movement tap (deferring it let the cursor move; see CONCEPT.md "Touch recognition"), passes clicks, never drops a `mouseUp` whose `mouseDown` passed.
  - `Tests/TapboardCoreTests/` – rule tests on synthetic frames and trace tests on `Traces/*.json` (copies of `spike/traces/`); `ProfilesTests`, `ScriptingTests`, `MIDIOutTests` (a CoreMIDI loopback).
- `App/Sources/` – `main.swift`, `AppDelegate`, `EdgeEngine` (wiring, `@Observable`: edges, corners, rhythms, glyphs, grid pages and controls, history scrubbing, typing guard), `StatusItemController` (menu, pause, Show Layout, Open tapboard), `MenuBarIcon` (the app icon in one colour with its states), `MainWindow` (the app window: sidebar with Standard and the profiles, the selected layout), `TrackpadView` (the live trackpad drawing used in the window, menu bar, overlay, gallery and onboarding), `ZoneSheets` (the inspector forms for edges and corners, the letter sheet) + `ActionEditor` + `ActionLibrary` (every kind of action, the searchable library, named keys, recents), `Activity` + `ActivityView` (the timeline of decisions with suggested fixes), `MenuBarView` (the popover), `PresetGallery` (the catalog's cards, the code confirmation, app chooser, letter shapes), `PresetCatalog` (downloading, verifying and holding presets), `PresetLayer` + `PresetViews` (switched-on presets, profiles on top of them, notices after updates, the one-time conversion of copies), `GlobalHotKey` (the pause shortcut), `Updater` (Sparkle: the daily check and "Check for Updates…", off without a signing key), `GridEditor` (pages of a dedicated trackpad), `LayoutEditing` (saving the standard layout and profiles), `HUD` (non-activating glass panel: levels, actions, lists), `LayoutOverlay` (the layout of a dedicated pad or the shared one), `History` (clipboard history, window list via accessibility), `Conflicts` (other trackpad tools running), `Onboarding`, `ProfileManager` (folder watching and switching, import/export, frontmost app), `ScriptBridge`, `SettingsWindow` + `SettingsTabs` + `SettingsStore` (General, Tuning, MIDI & Scripts, Diagnostics; launch at login), `TouchViewer` (live view of the trackpad, a Settings tab), `RenderSelfTest`.
- `presets/` – the community presets, one folder each (profile plus its scripts), the lists in `_app-shortcuts/` (keys suggested per app) and `_conflicts/` (other trackpad tools), and the generated `index.json`. The app fetches it from GitHub at start and ships a copy; `make presets` rewrites the index, `ProfilesTests` reads every preset and fails when the index is stale. Rules for contributors in `presets/README.md`.
- `Packages/Tapboard/Sources/tapboard-presets/` – the command behind `make presets` (`write` / `check`).
- `spike/` – the throwaway spike (`tapspike`), its guided session scripts, `SPIKE.md` and the recorded traces. Not part of the app; keep it as the reference for measurements.
- `App/Resources/tapboard.icon` – the app icon (Icon Composer: SVG layers and `icon.json`); `docs/icon.png` is a preview rendered with `ictool`.
- `App/Localizable.xcstrings` – the app's texts: English source, German translation. `scripts/strings.py` keeps it in step (`make strings`): the compiler extracts literals from the app target; `String(localized: "…")` in the packages is found by the script (no interpolation there).
- `scripts/` – `strings.py` (the catalog), `sign-app.sh` (inside-out signing incl. Sparkle, used by `make build`), `make-dmg.sh`/`release-dmg.sh` (the disk image for downloading by hand; `attach-dmg.sh` and the Disk image workflow add one to a release that is already out), and the release pipeline from the sibling apps: `build-app.sh`, `release-app.sh` (notarize, staple, appcast, cask), `ci-signing.sh`; `.github/workflows/release.yml`, `packaging/homebrew/`. How to release: [docs/RELEASE.md](docs/RELEASE.md).
- `Makefile` – `make test`, `make build`, `make run`, `make strings`, `make presets`.

## Conventions

- Swift 6 language mode with strict concurrency. UI and engine state `@MainActor` + `@Observable`.
- Tests with Swift Testing (`import Testing`). `TapboardCore` must stay testable with `swift test`, without AppKit and without a trackpad. New recognizer behaviour gets a rule test and, where possible, a trace test; record new traces with `spike/` (`tapspike record`) when a real gesture is needed.
- Feature branches and pull requests into `main`. Tests first.
- Defaults (strip width, palm width, windows, haptic ids) come from measurements; change them only with a measurement, and note it in CONCEPT.md "Touch recognition".
- Private API calls stay inside `CMultitouch`/`MultitouchBridge`/`Haptics`/`SystemControls`, plus the script time limit in `Scripting`; each is looked up at run time and fails soft. The cursor warp only via `InputGate`.
- Self-tests without a person at the trackpad: launch the app with `--selftest-controls` (reads every control) or `--selftest-gate` (synthetic moves against the cursor hold), `--selftest-hud` (every HUD layout for a second; look at the screen, `screencapture` lacks the permission), `--main` / `--settings` / `--onboarding` (open those windows on launch), `--selftest-profiles` (presets in memory, simulated frontmost apps), `--selftest-preset-layer` (conversion, holding, notices and the first change, in a temporary folder; settings are put back), `--selftest-presets` (refresh the catalog and list it; add `-presetsURL http://localhost:8765/` to serve a folder with `python3 -m http.server`), `--selftest-reload` (trackpad hot-plug path), `--selftest-render <folder>` (the app window, dialogs, grid editor, settings, overlays and the list HUD as PNG files, without glass; read them to check layout), e.g. `open -W -n --stdout out.txt <app> --args --selftest-gate`.
- Never log touch coordinates at info level or above; decisions at debug level only.
- Every text a person reads is localizable: SwiftUI literals as they are, other strings through `String(localized:)` (format strings: `String(format: String(localized: "… %.0f ms"), x)`); user data (profile and preset names, app names) is not. After adding or changing texts run `make strings` and translate what it lists into `App/Localizable.xcstrings`. Key combos display through `KeyCombo.description`, which follows the keyboard layout (`KeyboardLayout` in `ActionRunner`).
- Identifiers: bundle id `me.raddatz.tapboard`, team `MDQY93XVHF`, logger subsystem = bundle id.
- Dependencies: Yams (profiles), and Sparkle 2 for self-updates, as decided in CONCEPT.md. Nothing else in the app. Build tools outside the app: XcodeGen, and dmgbuild for the disk image's layout (pip, into `build/dmgbuild`, pinned in `scripts/make-dmg.sh`).

## Commands

```bash
make test       # TapboardCore tests incl. recorded traces (swift test, no app target)
```

```bash
make presets    # check every preset and write presets/index.json
```

```bash
make build      # xcodegen + xcodebuild, then sign with the Developer ID identity
```

```bash
make run        # build, quit a running instance, launch the menu bar app
```

- The event tap needs "Device Control and Data Access" (System Settings → Privacy & Security; called Accessibility before macOS 27, see `PermissionName`). Signing with the team identity keeps the grant across rebuilds; an ad-hoc build (`IDENTITY=-`) loses it on every build.
- `ENABLE_DEBUG_DYLIB` is off: the re-signed app would otherwise fail to load the ad-hoc signed `tapboard.debug.dylib`.
- xcodebuild prints DVTCoreDeviceCore/CoreSimulator plug-in errors on this machine; they are unrelated to the build.
- Testing input behaviour needs a person at the trackpad: say what to do, then read the outcome (Touch Viewer, `log stream --predicate 'subsystem == "me.raddatz.tapboard"' --level debug`).
- Shell pitfalls: `cp`/`rm` may be aliased to interactive versions (use `/bin/cp -f`, `/bin/rm -f`); `rm` on variables only with `"${VAR:?}"`.
