import Foundation
import Profiles
import TapboardCore
import Testing

/// The catalog the app downloads from GitHub (presets/README.md).
@Suite("Preset catalog")
struct PresetIndexTests {
    @Test("index.json is up to date with the preset folders (run `make presets`)")
    func upToDate() throws {
        let built = try PresetIndex.build(from: PresetFolder.url).encoded()
        let stored = try Data(contentsOf: PresetFolder.url.appending(path: "index.json"))
        #expect(String(decoding: stored, as: UTF8.self) == String(decoding: built, as: UTF8.self))
    }

    @Test("Each entry lists its profile first, its scripts after, and says whether it runs code")
    func entries() throws {
        let index = try PresetIndex.build(from: PresetFolder.url)
        #expect(index.presets.count == PresetFolder.profilePaths.count)
        let pomodoro = try #require(index.presets.first { $0.id == "pomodoro" })
        #expect(pomodoro.files == ["pomodoro/pomodoro.yaml", "pomodoro/pomodoro.js"])
        #expect(pomodoro.runsCode && !pomodoro.isForApps)
        let resolve = try #require(index.presets.first { $0.id == "davinci-resolve" })
        #expect(!resolve.runsCode && resolve.isForApps)
        #expect(resolve.summary == "Jog along the bottom edge, timeline zoom on the right edge.")
        #expect(pomodoro.summary == "A Pomodoro timer on the top-left corner: a double tap starts 25 minutes (or shows what is left), a long press stops it.")
        #expect(index.presets.allSatisfy { $0.files.allSatisfy(PresetIndex.isSafe) })
        #expect(try PresetIndex.decode(index.encoded()) == index)
    }

    @Test("The app shortcut lists and the conflict list read without warnings and are in the index")
    func lists() throws {
        let index = try PresetIndex.build(from: PresetFolder.url)
        let shortcuts = try #require(index.appShortcuts)
        #expect(shortcuts.map(\.path).contains("_app-shortcuts/davinci-resolve.yaml"))
        for file in shortcuts {
            let list = try AppShortcuts(yaml: String(contentsOf: PresetFolder.url.appending(path: file.path), encoding: .utf8))
            #expect(list.warnings.isEmpty && !list.apps.isEmpty && !list.shortcuts.isEmpty, "\(file.path)")
        }
        let resolve = try AppShortcuts(yaml: String(contentsOf: PresetFolder.url.appending(path: "_app-shortcuts/davinci-resolve.yaml"), encoding: .utf8))
        #expect(resolve.applies(to: "com.blackmagic-design.davinciresolve"))
        #expect(resolve.shortcuts.first { $0.name == "Blade" }?.key == KeyCombo("cmd+b"))
        #expect(index.conflicts?.path == PresetIndex.conflictsFile)
        let conflicts = try ConflictList(yaml: String(contentsOf: PresetFolder.url.appending(path: PresetIndex.conflictsFile), encoding: .utf8))
        #expect(conflicts.matches(name: "BetterTouchTool", bundleID: "com.hegenberg.BetterTouchTool"))
        #expect(conflicts.matches(name: "Helper", bundleID: "com.example.multitouch"))
        #expect(!conflicts.matches(name: "Brinkmann Notes", bundleID: "com.brinkmann.notes"))
        #expect(!conflicts.matches(name: "Safari", bundleID: "com.apple.Safari"))
    }

    @Test("A list with a mistake is refused, an older catalog without lists still reads")
    func listMistakes() throws {
        let list = try AppShortcuts(yaml: "apps: [x]\nshortcuts:\n  - { name: Go, key: \"cmd+nonsense\" }\n  - { key: a }")
        #expect(list.warnings.count == 3)
        let old = try PresetIndex.decode(Data(#"{"version":1,"presets":[]}"#.utf8))
        #expect(old.appShortcuts == nil && old.conflicts == nil)
    }

    @Test("Only plain folder/file paths are downloaded or written", arguments: [
        ("zoom/zoom.yaml", true), ("pomodoro/pomodoro.js", true),
        ("../zoom.yaml", false), ("zoom/../../x.yaml", false), ("/etc/zoom.yaml", false), ("zoom/.hidden.yaml", false),
        ("zoom/zoom.sh", false), ("Zoom/zoom.yaml", false), ("zoom.yaml", false), ("a/b/c.yaml", false),
    ])
    func safePaths(path: String, safe: Bool) {
        #expect(PresetIndex.isSafe(path) == safe)
    }

    @Test("A preset with a warning is refused")
    func refusesWarnings() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "tapboard-presets-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "bad"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "name: Bad\nmatch: [x]\nzones: { left: loudness }".write(to: folder.appending(path: "bad/bad.yaml"), atomically: true, encoding: .utf8)
        #expect(throws: PresetIndex.BuildError.self) { try PresetIndex.build(from: folder) }
    }

    @Test("A shortcut's name may come in several languages; English is required and the fallback")
    func translatedNames() throws {
        let list = try AppShortcuts(yaml: "apps: [x]\nshortcuts:\n  - { name: { en: Back, de: Zurück }, key: \"cmd+left\" }\n  - { name: Mark In, key: i }")
        #expect(list.warnings.isEmpty)
        #expect(list.shortcuts[0].name == "Back")
        #expect(list.shortcuts[0].name(in: ["de-DE", "en"]) == "Zurück")
        #expect(list.shortcuts[0].name(in: ["fr-FR"]) == "Back")
        #expect(list.shortcuts[1].name(in: ["de"]) == "Mark In")
        let noEnglish = try AppShortcuts(yaml: "apps: [x]\nshortcuts:\n  - { name: { de: Zurück }, key: a }")
        #expect(noEnglish.warnings.contains("shortcut 1: name: needs en:"))
    }

    @Test("Keys that need option on common layouts are noted; the repo's presets have none")
    func layoutNotes() throws {
        #expect(PresetIndex.layoutNotes(in: PresetFolder.url).isEmpty)
        let folder = FileManager.default.temporaryDirectory.appending(path: "layout-notes-\(UUID())")
        try FileManager.default.createDirectory(at: folder.appending(path: "web"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "name: Web\nmatch: [x]\nzones:\n  left:\n    control: swipe\n    action: { key: { backward: \"cmd+[\", forward: \"cmd+]\" } }"
            .write(to: folder.appending(path: "web/web.yaml"), atomically: true, encoding: .utf8)
        let notes = PresetIndex.layoutNotes(in: folder)
        #expect(notes.count == 1 && notes[0].hasPrefix("web/web.yaml: cmd+[, cmd+]"))
    }
}
