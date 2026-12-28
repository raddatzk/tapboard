import Foundation
import Profiles
import Testing
import TapboardCore

/// The app edits profiles and writes them back: what it writes must read back as the same profile.
@Suite("Writing profiles")
struct ProfileWriterTests {
    private func roundTrip(_ profile: Profile, file: URL? = nil) throws -> Profile {
        try Profile(yaml: profile.yaml, file: file)
    }

    @Test("Every preset reads back the same, scripts stay files", arguments: PresetFolder.profilePaths)
    func presets(path: String) throws {
        let original = try PresetFolder.profile(path)
        let copy = try roundTrip(original, file: original.file)
        #expect(copy.warnings.isEmpty, "\(copy.warnings)\n\(original.yaml)")
        #expect(copy.name == original.name && copy.match == original.match && copy.extends == original.extends)
        #expect(copy.layout == original.layout, "\(original.yaml)")
        #expect(copy.scriptFiles == original.scriptFiles)
        if !original.scriptFiles.isEmpty { #expect(original.yaml.contains("jsFile")) }
    }

    @Test("Values YAML would misread are quoted; multi-line scripts become blocks")
    func tricky() throws {
        var layout = Layout()
        layout.edges[.left] = .off
        layout.edges[.right] = .stepper(forward: .key(KeyCombo("cmd+shift+=")!), backward: .key(KeyCombo("1")!), detentMM: 2.5)
        layout.edges[.top] = .midi(controller: 7, channel: 2)
        layout.edges[.bottom] = .swipe(forward: .url("https://example.com/a#b"), backward: .shell("echo 'hi: there'"), distanceMM: nil)
        layout.corners[.topLeft] = CornerZone(tap: .script("let a = 1\ntapboard.hud('x: ' + a)"), hold: KeyCombo("space"),
                                              patterns: [:])
        layout.corners[.bottomRight] = CornerZone(double: .builtin(.playPause), patterns: ["..-": .shortcut("Yes"), "-": .appleScript("beep")])
        layout.glyphs = ["Y": .builtin(.mute), "N": .url("no")]
        var page = Grid(columns: 2, rows: 2, cells: [[.key(KeyCombo("kp1")!), nil], [nil, .builtin(.mute)]],
                        controls: [GridControl(.xy(x: .midi(controller: 1, channel: 1), y: .level(.volume)), column: 1, row: 0, height: 2, name: "Pad")],
                        name: "On")
        layout.pages = [page, .numpad]
        let profile = Profile(name: "No", match: ["com.example.app", "*"], extends: "Base", layout: layout)
        let copy = try roundTrip(profile)
        #expect(copy.warnings.isEmpty, "\(copy.warnings)\n\(profile.yaml)")
        #expect(copy.name == "No" && copy.match == ["com.example.app", "*"] && copy.extends == "Base")
        #expect(copy.layout == layout, "\(profile.yaml)")
        page.name = nil
        layout.pages = [page]
        #expect(try roundTrip(Profile(name: "One", layout: layout)).layout == layout)
    }

    @Test("Split edges read and write their halves by name")
    func splitEdges() throws {
        let profile = try Profile(yaml: """
            name: Split
            zones:
              right: { lower: volume, upper: off }
              bottom:
                right: { control: swipe, forward: nextTrack, backward: previousTrack }
              top: { left: { left: volume } }
            """)
        #expect(profile.layout.edges[.right] == .split(lower: .level(.volume), upper: .off))
        #expect(profile.layout.edges[.bottom] == .split(
            lower: .off, upper: .swipe(forward: .builtin(.nextTrack), backward: .builtin(.previousTrack), distanceMM: nil)))
        #expect(profile.layout.edges[.top] == nil)
        #expect(profile.warnings.count == 1, "\(profile.warnings)")
        let copy = try roundTrip(profile)
        #expect(copy.layout == profile.layout && copy.warnings.isEmpty, "\(profile.yaml)")
        #expect(profile.yaml.contains("lower: volume"))
        #expect(profile.layout.actions.count == 2)
    }

    @Test("Comments are noticed, file names are safe")
    func helpers() {
        #expect(Profile.hasComments("# top\nname: A"))
        #expect(Profile.hasComments("name: A # note"))
        #expect(!Profile.hasComments("name: A\nzones: {}"))
        #expect(Profile.fileName(for: "Resolve / Color") == "Resolve - Color.yaml")
        #expect(Profile.fileName(for: "  ") == "Profile.yaml")
    }

    @Test("Key combos read back from their profile text")
    func keyText() {
        for text in ["cmd+shift+4", "ctrl+opt+left", "fn+f5", "kp0", "space", "cmd+="] {
            let combo = KeyCombo(text)!
            #expect(KeyCombo(combo.profileText) == combo, "\(text) → \(combo.profileText)")
            #expect(KeyCombo(keyCode: combo.keyCode, modifiers: combo.modifiers) == combo)
        }
        #expect(KeyCombo(keyCode: 0xFF, modifiers: []) == nil)
    }

    @Test("A single action reads back from its YAML")
    func actionYAML() {
        let actions: [Action] = [.builtin(.mute), .key(KeyCombo("cmd+shift+z")!), .shortcut("Focus"), .url("https://a.b/c#d"),
                                 .shell("echo 'a: b'"), .appleScript("beep"), .script("let a = 1\ntapboard.hud('x')")]
        for action in actions { #expect(Action(yaml: action.yaml) == action, "\(action.yaml)") }
        #expect(Action(yaml: "nonsense: [") == nil)
    }

    @Test("An action's own name is read, shown and written back")
    func namedActions() throws {
        let command = Action.shell("launchctl kickstart pep")
        let named = command.named("Toggle PEP")
        #expect(Action(yaml: "{ shell: launchctl kickstart pep, name: Toggle PEP }") == named)
        #expect(named.title == "Toggle PEP" && named.name == "Toggle PEP" && named.unnamed == command)
        #expect(Action(yaml: named.yaml) == named, "\(named.yaml)")
        #expect(named.named("Other") == command.named("Other"))
        #expect(named.named("") == command && named.named(nil) == command)
        #expect(command.title != "Toggle PEP" && command.name == nil)
        // A name alone, or two kinds, is no action; built-ins keep their own names.
        #expect(Action(yaml: "{ name: Toggle PEP }") == nil)
        #expect(Action(yaml: "{ shell: a, url: b }") == nil)
        #expect(Action.builtin(.mute).named("Quiet") == .builtin(.mute))
        // Names YAML would misread, and a name still being typed.
        for name in ["Off", "1", "a: b", "PEP "] {
            let action = command.named(name)
            #expect(Action(yaml: action.yaml) == action, "\(action.yaml)")
        }
    }

    @Test("A name doesn't hide that a layout runs code")
    func namedCode() {
        var layout = Layout()
        layout.corners[.topLeft] = CornerZone(tap: Action.shell("rm x").named("Mute"))
        #expect(layout.runsCode)
        #expect(layout.actions == [.shell("rm x")])
    }

    @Test("A named script file stays a file")
    func namedScriptFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "tapboard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "tapboard.hud('x')".write(to: folder.appending(path: "x.js"), atomically: true, encoding: .utf8)
        let file = folder.appending(path: "p.yaml")
        let profile = try Profile(yaml: "name: P\nglyphs: { M: { jsFile: x.js, name: Timer } }", file: file)
        #expect(profile.warnings.isEmpty, "\(profile.warnings)")
        #expect(profile.layout.glyphs["M"] == Action.script("tapboard.hud('x')").named("Timer"))
        #expect(profile.yaml.contains("jsFile: x.js"))
        #expect(try roundTrip(profile, file: file).layout == profile.layout)
    }
}
