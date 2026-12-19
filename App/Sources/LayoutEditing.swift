import AppKit
import Profiles
import TapboardCore

/// What the app window edits: the standard layout (saved in the settings) or a profile file.
enum LayoutTarget: Hashable {
    case standard
    case profile(URL)
    /// A switched-on preset nobody changed yet; the first change makes a profile on top of it.
    case preset(String)
}

struct ScriptLogEntry: Identifiable, Hashable {
    let id = UUID()
    let date: Date
    let message: String
    var isError: Bool { message.hasPrefix("script error") || message.contains("stopped after") }
}

extension EdgeEngine {
    /// The standard layout: the trackpad editor's, or the one from the edge and corner menus of
    /// earlier versions.
    static func baseLayout(of settings: Settings) -> Layout {
        if let yaml = settings.layoutYAML, let profile = try? Profile(yaml: yaml) { return profile.layout }
        return settings.layout
    }

    /// Saves the standard layout; every zone is written, "off" included.
    func setBaseLayout(_ layout: Layout) {
        var full = layout
        for edge in Edge.allCases where full.edges[edge] == nil { full.edges[edge] = .off }
        for corner in Corner.allCases where full.corners[corner] == nil { full.corners[corner] = .off }
        settings.layoutYAML = Profile(name: "Standard", layout: full).yaml
    }

    /// Back to the layout of a fresh install.
    func restoreBaseLayout() {
        settings.layoutYAML = nil
        settings.edges = Settings.standard.edges
        settings.corners = Settings.standard.corners
    }

    func addScriptLog(_ message: String) {
        scriptLogAppend(ScriptLogEntry(date: Date(), message: message))
    }

    /// A tick and an end stop on every trackpad, at the chosen strength (Settings → General).
    func testHaptics() {
        playOnEveryTrackpad(.tick)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            self.playOnEveryTrackpad(.endStop)
        }
    }

    /// For MIDI learn: a control change sweeping up and back on one controller.
    func sendTestMIDI(controller: Int, channel: Int) {
        guard let send = midiSender else { return }
        Task { @MainActor in
            for value in Array(stride(from: 0, through: 127, by: 8)) + Array(stride(from: 127, through: 0, by: -8)) {
                send(controller, channel, value)
                try? await Task.sleep(for: .milliseconds(15))
            }
            send(controller, channel, 64)
        }
    }
}

extension ProfileManager {
    func profile(at file: URL) -> Profile? {
        library.profiles.first { $0.file?.standardizedFileURL == file.standardizedFileURL }
    }

    /// Writes a profile to its file (or a new one) and reloads at once. Returns the file.
    @discardableResult
    func save(_ profile: Profile) throws -> URL {
        let file = profile.file ?? uniqueFile(for: profile.name)
        try profile.yaml.write(to: file, atomically: true, encoding: .utf8)
        reload()
        return file
    }

    /// A new, empty profile for an app (or every app with "*").
    func create(name: String, match: [String]) throws -> URL {
        try save(Profile(name: name, match: match))
    }

    func duplicate(_ profile: Profile) throws -> URL {
        var copy = profile
        copy.name = profile.name + String(localized: " copy")
        copy.file = nil
        let file = try save(copy)
        // Scripts loaded with jsFile: stay next to it, so the copy reads them too.
        return file
    }

    /// Moves a profile file to the Trash (scripts stay: other profiles may load them).
    func trash(_ profile: Profile) throws {
        guard let file = profile.file else { return }
        try FileManager.default.trashItem(at: file, resultingItemURL: nil)
        reload()
    }

    /// Whether the file on disk has comments that saving from the app would remove.
    func hasComments(_ profile: Profile) -> Bool {
        guard let file = profile.file, let text = try? String(contentsOf: file, encoding: .utf8) else { return false }
        return Profile.hasComments(text)
    }

    private func uniqueFile(for name: String) -> URL {
        let base = Profile.fileName(for: name)
        var file = folder.appending(path: base)
        var n = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = folder.appending(path: base.replacingOccurrences(of: ".yaml", with: " \(n).yaml"))
            n += 1
        }
        return file
    }
}
