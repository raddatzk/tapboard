# tapboard

Turns your Mac's trackpad into a control surface. Slide along an edge to change volume or brightness and feel every step through the Force Touch actuator; tap a corner to trigger an action; use a second Magic Trackpad as a control desk.

What it does:

- **Edges** as sliders with haptic detents: volume, brightness (external displays too, over DDC), keyboard light; swipes for tracks; a jog wheel or any pair of keys per app; MIDI faders; scrubbing through the clipboard or the app's windows.
- **Corners** as buttons: tap, double tap, long press, a key held while the finger rests (push-to-talk), tap rhythms like short-short-long.
- **Letters** drawn while holding Fn (experimental).
- **Profiles** per app as YAML files, with [community presets](presets/) for DaVinci Resolve, Final Cut Pro, Keynote, browsers, Zoom, Teams, Figma, IntelliJ, Xcode, Home Assistant, Shortcuts and more; the app fetches new ones from GitHub, so they don't wait for a release. Actions are keys, Shortcuts, shell commands, AppleScript, URLs or JavaScript.
- **A second Magic Trackpad** as a control desk: pages of buttons, faders and XY pads, or a numpad, with an on-screen overlay.

Everything is set up in the app window (menu bar icon → Open tapboard…): a drawing of the trackpad where a click on an edge or corner opens its dialog, with the standard layout and every profile in the sidebar. Profiles stay plain YAML files you can also edit by hand.

> Early development. The concept is in [docs/CONCEPT.md](docs/CONCEPT.md), the measurements behind it in [spike/SPIKE.md](spike/SPIKE.md).

## Build

Runs on macOS 26 and later. Building needs Xcode 27 (the macOS 27 SDK) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
make test
```

```bash
make run
```

On first launch, tapboard asks for **Device Control and Data Access** (System Settings → Privacy & Security; **Accessibility** on macOS 26). It needs it to keep the pointer still while you use an edge. Reading the trackpad itself needs no permission.

## License

MIT, see [LICENSE](LICENSE).
