<p align="center"><img src="docs/icon.png" width="128" alt="tapboard icon"></p>

# tapboard

Turns your Mac's trackpad into a control surface. Slide along an edge to change the volume and feel every step through the Force Touch trackpad, tap a corner to play or pause, or use a second Magic Trackpad as a control desk.

- **Edges as sliders with haptic detents:** volume, display brightness (external displays too, over DDC), keyboard light. Swipe the bottom edge for the previous or next track. Per app, an edge can be a jog wheel, any pair of keys, a MIDI fader, or a scrub through your clipboard history or the app's windows.
- **Corners as buttons:** tap, double tap, long press, a key held while your finger rests (push-to-talk), or a rhythm like short-short-long.
- **Profiles per app:** when an app comes to the front, its layout takes over. Actions can be keys, Shortcuts, shell commands, AppleScript, URLs or JavaScript.
- **[Community presets](presets/)** for DaVinci Resolve, Final Cut Pro, Keynote and PowerPoint, the browsers, Zoom, Teams, Figma, IntelliJ IDEA, Xcode, Home Assistant, Shortcuts and more. New and updated presets arrive from GitHub without waiting for a release.
- **A second Magic Trackpad as a control desk:** pages of buttons, faders and XY pads, or a numpad, with an on-screen overlay.
- **Letters** drawn while holding Fn (experimental).

The pointer stays put while you use an edge or a corner, and the rest of the trackpad works as always.

## Install

```bash
brew install --cask raddatzk/tap/tapboard
```

Or download `tapboard-….dmg` from the [latest release](https://github.com/raddatzk/tapboard/releases/latest), open it and drag tapboard to Applications. It is signed with Developer ID and notarized.

Requires macOS 26 or later on Apple silicon.

### The permission

On first launch tapboard walks you through the one permission it needs: **Device Control and Data Access** in System Settings → Privacy & Security (on macOS 26 it is called **Accessibility**). tapboard uses it to keep the pointer still while you use an edge. Reading the trackpad needs no permission, and tapboard never records what you type.

### Updates

tapboard updates itself with [Sparkle](https://sparkle-project.org): it checks for a new version once a day (Settings → General → Updates, or "Check for Updates…" in the menu bar menu). For that reason `brew upgrade` leaves it alone; to update with Homebrew anyway:

```bash
brew upgrade --cask --greedy tapboard
```

### Uninstall

```bash
brew uninstall --cask tapboard
```

`--zap` also removes your settings, profiles and cached presets. Without Homebrew, quit tapboard and move it to the Bin; your profiles stay in `~/Library/Application Support/tapboard`.

## Getting started

tapboard lives in the menu bar. Its menu pauses it for an hour (or with a shortcut you choose), shows the current layout on screen, and opens the app window.

- **The standard layout** works right away: right edge volume, left edge brightness, top edge keyboard light, bottom edge previous/next track, a double tap top right for mute and bottom left for play/pause.
- **Change it in the app window** (menu bar icon → Open tapboard…): a drawing of your trackpad where a click on an edge or corner opens its settings. An edge can be split into two halves, each with its own control or none. The sidebar holds the standard layout and every profile.
- **Presets:** browse the gallery, switch on the ones for your apps, and they apply whenever that app is in front. A profile of your own can build on a preset and change just what you want.
- **Activity** shows what tapboard recognised and why, and suggests a fix when a gesture didn't land.
- **Settings** has the timings and zone widths, haptics, the on-screen levels, MIDI, scripts, and accessibility options (VoiceOver announcements, wider zones, longer timings).

### Profiles

Profiles are YAML files in `~/Library/Application Support/tapboard/Profiles` (the folder can be changed in Settings). The app writes them for you; you can also edit them by hand, and tapboard picks up every change. This is the Final Cut Pro preset:

```yaml
name: Final Cut Pro
match:
  - com.apple.FinalCut
zones:
  bottom:
    control: jog
    detent: 2            # one frame per 2 mm
    action: { key: { backward: "left", forward: "right" } }
  right:
    control: slider
    detent: 6
    action: { key: { up: "cmd+=", down: "cmd+-" } }
  corner.topRight:
    double: { key: "space" }
```

[presets/README.md](presets/README.md) explains how presets are organised and how to contribute one.

## Build

Building needs Xcode 27 (the macOS 27 SDK) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
make test     # the recognizer against recorded trackpad traces, profiles, scripting, MIDI
```

```bash
make run      # build, sign and launch the menu bar app
```

Local builds are signed with your Developer ID identity so the permission survives rebuilds; `make run IDENTITY=-` builds ad hoc. How tapboard reads the trackpad and why it decides what it decides is in [docs/CONCEPT.md](docs/CONCEPT.md), the measurements behind it in [spike/SPIKE.md](spike/SPIKE.md), and how a release is made in [docs/RELEASE.md](docs/RELEASE.md).

## License

MIT, see [LICENSE](LICENSE).
