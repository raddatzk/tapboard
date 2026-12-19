import Foundation
import Profiles
import Testing
import TapboardCore

/// Presets as a layer (docs/CONCEPT.md "Presets"): switched on, they follow the catalog; a profile
/// with `extends: preset:<id>` changes single zones on top and keeps them through updates.
@Suite("Preset layer")
struct PresetLayerTests {
    let base = Settings.standard.layout
    let preset = try! Profile(yaml: """
        name: DaVinci Resolve
        match: [com.blackmagic-design.DaVinciResolve]
        zones:
          bottom: { control: jog, forward: { key: right }, backward: { key: left } }
          right: brightness
          corner.topLeft: { tap: { key: "cmd+z" } }
        """)
    let resolve = "com.blackmagic-design.DaVinciResolve"

    @Test("A switched-on preset applies by itself")
    func standalone() {
        var library = ProfileLibrary()
        library.presets["davinci-resolve"] = preset
        let (layout, used) = library.layout(for: resolve, base: base)
        #expect(used?.name == "DaVinci Resolve")
        #expect(layout.zone(.right) == .level(.brightness))
        #expect(layout.zone(.left) == base.zone(.left))
    }

    @Test("A profile that builds on it changes single zones and takes the rest from the preset")
    func overlay() throws {
        var library = ProfileLibrary()
        library.presets["davinci-resolve"] = preset
        let mine = try Profile(yaml: """
            name: DaVinci Resolve
            match: [com.blackmagic-design.DaVinciResolve]
            extends: preset:davinci-resolve
            zones: { right: volume }
            """)
        library.profiles = [mine]
        #expect(library.standalonePresets.isEmpty)
        #expect(library.covering("davinci-resolve") == [mine])
        let (layout, used) = library.layout(for: resolve, base: base)
        #expect(used == mine)
        #expect(layout.zone(.right) == .level(.volume))
        #expect(layout.zone(.bottom) == preset.layout.edges[.bottom])
        #expect(library.inherited(by: mine, base: base).zone(.right) == .level(.brightness))

        // A new version of the preset: unchanged zones of mine stay, the rest follows.
        var newer = preset
        newer.layout.edges[.bottom] = .swipe(forward: .key(KeyCombo("down")!), backward: .key(KeyCombo("up")!), distanceMM: nil)
        newer.layout.edges[.right] = .level(.keyboardLight)
        library.presets["davinci-resolve"] = newer
        let (updated, _) = library.layout(for: resolve, base: base)
        #expect(updated.zone(.bottom) == newer.layout.edges[.bottom])
        #expect(updated.zone(.right) == .level(.volume))
        // What the app warns about: zones the preset changed that the profile sets itself.
        #expect(newer.layout.changedParts(from: preset.layout).intersection(mine.layout.parts) == [.edge(.right)])
    }

    @Test("A profile that builds on a preset that is off acts on the standard layout")
    func missingPreset() throws {
        var library = ProfileLibrary()
        library.profiles = [try Profile(yaml: "name: Mine\nmatch: [x]\nextends: preset:gone\nzones: { right: volume }")]
        let (layout, _) = library.layout(for: "x", base: base)
        #expect(layout.zone(.left) == base.zone(.left))
        #expect(library.parents(of: library.profiles[0]).isEmpty)
    }

    @Test("A global preset applies everywhere unless a profile builds on it")
    func globalPreset() throws {
        var library = ProfileLibrary()
        let pomodoro = try Profile(yaml: "name: Pomodoro\nmatch: [\"*\"]\nzones: { corner.bottomRight: { double: playPause } }")
        library.presets["pomodoro"] = pomodoro
        #expect(library.layout(for: "com.apple.finder", base: base).layout.zone(.bottomRight).double == .builtin(.playPause))
        library.profiles = [try Profile(yaml: "name: Pomodoro\nmatch: [\"*\"]\nextends: preset:pomodoro\nzones: { corner.bottomRight: { tap: mute } }")]
        let corner = library.layout(for: "com.apple.finder", base: base).layout.zone(.bottomRight)
        #expect(corner.tap == .builtin(.mute))
        #expect(library.globalProfiles.count == 1)
    }

    @Test("Turning a copied preset into the zones that differ, nothing else")
    func migration() throws {
        var copy = preset.layout
        copy.edges[.right] = .level(.volume)        // changed
        copy.corners[.topLeft] = nil                 // removed: came from Standard
        copy.edges[.left] = .history(.clipboard)     // added
        let overlay = copy.overlay(onto: preset.layout, resolvedBase: base)
        #expect(overlay.parts == [.edge(.right), .corner(.topLeft), .edge(.left)])
        #expect(overlay.corners[.topLeft] == base.zone(.topLeft))
        #expect(base.overlaid(with: preset.layout).overlaid(with: overlay) == base.overlaid(with: copy))
        #expect(preset.layout.overlay(onto: preset.layout, resolvedBase: base).parts.isEmpty)
    }

    @Test("Part keys round-trip", arguments: [LayoutPart.edge(.left), .corner(.topRight), .glyph("S"), .pages])
    func partKeys(part: LayoutPart) {
        #expect(LayoutPart(key: part.key) == part)
    }
}
