import Foundation
import Profiles
import Testing
import TapboardCore

@Suite("Profiles")
struct ProfileTests {
    @Test("The concept's example reads as intended")
    func conceptExample() throws {
        let profile = try Profile(yaml: """
        name: DaVinci Resolve
        match:
          - com.blackmagic-design.DaVinciResolve
        extends: default
        zones:
          bottom:
            control: jog
            detent: 1
            action: { key: { backward: "left", forward: "right" } }
          right:
            control: slider
            action: { key: { up: "cmd+=", down: "cmd+-" } }
          corner.topRight:
            double: { key: "space" }
            long: { shortcut: "Render current timeline" }
        """)
        #expect(profile.warnings.isEmpty)
        #expect(profile.layout.zone(.bottom) == .stepper(forward: .key(KeyCombo("right")!), backward: .key(KeyCombo("left")!), detentMM: 1))
        #expect(profile.layout.zone(.right) == .stepper(forward: .key(KeyCombo("cmd+=")!), backward: .key(KeyCombo("cmd+-")!), detentMM: 4))
        #expect(profile.layout.zone(.topRight) == CornerZone(double: .key(KeyCombo("space")!), long: .shortcut("Render current timeline")))
        #expect(profile.layout.edges[.left] == nil) // not mentioned: comes from the base
    }

    @Test("Levels, swipes, midi and off")
    func otherControls() throws {
        let profile = try Profile(yaml: """
        name: Mixed
        zones:
          left: brightness
          right: { control: slider, action: volume }
          top: { control: midi, cc: 7, channel: 2 }
          bottom: { control: swipe, action: tracks }
          corner.bottomLeft: { tap: mute, hold: "space" }
        """)
        #expect(profile.warnings.isEmpty)
        #expect(profile.layout.zone(.left) == .level(.brightness))
        #expect(profile.layout.zone(.right) == .level(.volume))
        #expect(profile.layout.zone(.top) == .midi(controller: 7, channel: 2))
        #expect(profile.layout.zone(.bottom) == .swipe(forward: .builtin(.nextTrack), backward: .builtin(.previousTrack), distanceMM: nil))
        #expect(profile.layout.zone(.bottomLeft) == CornerZone(tap: .builtin(.mute), hold: KeyCombo("space")))
    }

    @Test("Mistakes become warnings and disable only their zone or action")
    func warnings() throws {
        let profile = try Profile(yaml: """
        name: Typos
        colour: blue
        zones:
          rigth: volume
          left: { control: laser }
          bottom: { control: jog, action: { key: { forward: "right" } } }
          corner.topRight: { double: { key: "space" }, triple: mute, long: { key: "nokey" } }
          top: volume
        """)
        #expect(profile.warnings.count == 6, "\(profile.warnings)")
        #expect(profile.layout.zone(.top) == .level(.volume))
        #expect(profile.layout.zone(.topRight) == CornerZone(double: .key(KeyCombo("space")!)))
        #expect(profile.layout.edges[.left] == nil)
    }

    @Test("Files that are no profile are refused with a reason")
    func refused() {
        #expect(throws: Profile.ReadError.self) { try Profile(yaml: "just text") }
        #expect(throws: Profile.ReadError.self) { try Profile(yaml: "zones: {}") }
        #expect(throws: Profile.ReadError.self) { try Profile(yaml: "name: [unclosed") }
    }

    @Test("The frontmost app picks its profile, which extends the base and other profiles")
    func resolution() throws {
        let base = Settings.standard.layout
        let video = try Profile(yaml: """
        name: Video
        zones:
          bottom: { control: jog, action: { key: { backward: "left", forward: "right" } } }
          corner.topRight: { double: { key: "space" } }
        """)
        let resolve = try Profile(yaml: """
        name: Resolve
        match: [com.blackmagic-design.DaVinciResolve]
        extends: video
        zones:
          right: { control: slider, action: { key: { up: "cmd+=", down: "cmd+-" } } }
        """)
        let library = ProfileLibrary(profiles: [video, resolve])
        let (layout, profile) = library.layout(for: "com.blackmagic-design.davinciresolve", base: base)
        #expect(profile?.name == "Resolve")
        #expect(layout.zone(.left) == .level(.brightness))          // from the base
        #expect(layout.zone(.topRight).double == .key(KeyCombo("space")!)) // from Video
        if case .stepper = layout.zone(.bottom) {} else { Issue.record("bottom should be a jog") }
        if case .stepper = layout.zone(.right) {} else { Issue.record("right should be a zoom slider") }
        #expect(library.layout(for: "com.apple.finder", base: base).layout == base)
        #expect(library.layout(for: nil, base: base).profile == nil)
    }

    @Test("A grid for a dedicated trackpad, by name or cell by cell")
    func grids() throws {
        let named = try Profile(yaml: "name: Numbers\ngrid: numpad")
        #expect(named.layout.grid == .numpad)
        let custom = try Profile(yaml: """
        name: Deck
        grid:
          columns: 3
          cells:
            - [mute, { key: "cmd+c" }, ""]
            - [playPause, { shortcut: "Focus" }, laser]
        """)
        #expect(custom.warnings.count == 1)
        let grid = try #require(custom.layout.grid)
        #expect(grid.columns == 3 && grid.rows == 2)
        #expect(grid.action(row: 0, column: 1) == .key(KeyCombo("cmd+c")!))
        #expect(grid.action(row: 0, column: 2) == nil)
        #expect(grid.action(row: 1, column: 1) == .shortcut("Focus"))
    }

    @Test("A circular extends stops at the base")
    func circular() throws {
        let a = try Profile(yaml: "name: A\nmatch: [a]\nextends: B\nzones: { left: volume }")
        let b = try Profile(yaml: "name: B\nextends: A\nzones: { right: off }")
        let (layout, _) = ProfileLibrary(profiles: [a, b]).layout(for: "a", base: Settings.standard.layout)
        #expect(layout.zone(.left) == .level(.volume))
        #expect(layout.zone(.right) == .off)
    }

    @Test("Every preset reads without a warning and has zones", arguments: PresetFolder.profilePaths)
    func presets(path: String) throws {
        let profile = try PresetFolder.profile(path)
        #expect(profile.warnings.isEmpty, "\(path): \(profile.warnings)")
        #expect(!profile.match.isEmpty)
        #expect(!profile.layout.edges.isEmpty || !profile.layout.corners.isEmpty || !profile.layout.pages.isEmpty)
    }

    @Test("Loading a folder reads profiles and reports broken files")
    func folder() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "tapboard-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.copyItem(at: PresetFolder.url.appending(path: "davinci-resolve/davinci-resolve.yaml"),
                                         to: folder.appending(path: "Resolve.yaml"))
        try "zones: {}".write(to: folder.appending(path: "Broken.yml"), atomically: true, encoding: .utf8)
        try "ignored".write(to: folder.appending(path: "notes.txt"), atomically: true, encoding: .utf8)
        let library = ProfileLibrary.load(from: folder)
        #expect(library.profiles.map(\.name) == ["DaVinci Resolve"])
        #expect(library.failures.map(\.file) == ["Broken.yml"])
    }

    @Test("Grid pages with faders and XY pads; bad controls become warnings")
    func gridPages() throws {
        let profile = try Profile(yaml: """
        name: Desk
        grid:
          pages:
            - numpad
            - name: Mix
              columns: 4
              rows: 2
              cells:
                - [mute, null, null, null]
              controls:
                - fader: volume
                  at: [3, 0]
                  size: [1, 2]
                - xy: { x: { cc: 20 }, y: { cc: 21 }, channel: 2 }
                  at: [1, 0]
                  size: [2, 2]
                - fader: { cc: 7 }
                  at: [4, 0]
        """)
        #expect(profile.layout.pages.count == 2)
        #expect(profile.layout.pages[0] == .numpad)
        let mix = profile.layout.pages[1]
        #expect(mix.name == "Mix")
        #expect(mix.controls.count == 2)
        #expect(mix.controls[0].kind == .fader(.level(.volume)))
        #expect(mix.controls[1].kind == .xy(x: .midi(controller: 20, channel: 2), y: .midi(controller: 21, channel: 2)))
        #expect(mix.control(row: 1, column: 2) == 1)
        #expect(profile.warnings.count == 1, "\(profile.warnings)")
    }

    @Test("jsFile loads a script next to the profile")
    func scriptFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "tapboard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "tapboard.hud('hi')".write(to: folder.appending(path: "hi.js"), atomically: true, encoding: .utf8)
        let yaml = """
        name: Scripts
        zones:
          corner.topLeft: { tap: { jsFile: hi.js }, double: { jsFile: missing.js } }
        """
        let profile = try Profile(yaml: yaml, file: folder.appending(path: "scripts.yaml"))
        #expect(profile.layout.zone(.topLeft).tap == .script("tapboard.hud('hi')"))
        #expect(profile.scriptFiles == ["hi.js"])
        #expect(profile.warnings.count == 1)
    }

    @Test("Glyphs, rhythms and history zones")
    func glyphsRhythmsHistory() throws {
        let profile = try Profile(yaml: """
        name: Extras
        glyphs:
          M: { url: "message://" }
          N: mute
          "7": mute
        zones:
          left: clipboard
          right: { control: windows }
          corner.bottomRight:
            tap: playPause
            patterns:
              "..-": nextTrack
              "x": mute
            "--": previousTrack
        """)
        #expect(profile.layout.glyphs == ["M": .url("message://"), "N": .builtin(.mute)])
        #expect(profile.layout.zone(.left) == .history(.clipboard))
        #expect(profile.layout.zone(.right) == .history(.windows))
        let corner = profile.layout.zone(.bottomRight)
        #expect(corner.patterns == ["..-": .builtin(.nextTrack), "--": .builtin(.previousTrack)])
        #expect(corner.action(forPattern: ".") == .builtin(.playPause))
        #expect(profile.warnings.count == 2, "\(profile.warnings)")
    }

    @Test("Global profiles apply everywhere, under an app's own profile")
    func globalProfiles() throws {
        let global = try Profile(yaml: "name: G\nmatch: [\"*\"]\nzones: { left: volume, top: off }")
        let app = try Profile(yaml: "name: A\nmatch: [com.example.app]\nzones: { left: brightness }")
        let library = ProfileLibrary(profiles: [global, app])
        let base = Settings.standard.layout
        let (elsewhere, used) = library.layout(for: "com.apple.finder", base: base)
        #expect(elsewhere.zone(.left) == .level(.volume) && elsewhere.zone(.top) == .off)
        #expect(used?.name == "G")
        let (inApp, appProfile) = library.layout(for: "com.example.app", base: base)
        #expect(inApp.zone(.left) == .level(.brightness) && inApp.zone(.top) == .off)
        #expect(appProfile?.name == "A")
    }
}
