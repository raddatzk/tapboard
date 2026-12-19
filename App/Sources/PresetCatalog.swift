import Foundation
import os
import Profiles

/// The preset catalog (presets/README.md): community presets kept in the repository's `presets/`
/// folder, fetched from GitHub when the app starts so they change without a release. A copy from
/// build time ships in the app for when GitHub can't be reached; the last download is kept in
/// Application Support. Every downloaded file is checked against the catalog's SHA-256 and written
/// only under a plain `folder/file` name.
@MainActor
@Observable
final class PresetCatalog {
    struct Preset: Identifiable {
        let entry: PresetIndex.Entry
        let profile: Profile
        /// File name (without the folder) → contents, the profile first.
        let files: [(name: String, data: Data)]
        var id: String { entry.id }
        var yaml: String { String(decoding: files[0].data, as: UTF8.self) }
    }

    enum Source: Equatable {
        case bundled
        case downloaded(Date)
    }

    private(set) var presets: [Preset] = []
    /// Keys per app for the action library (`_app-shortcuts/`), and the conflicting tools.
    private(set) var appShortcuts: [AppShortcuts] = []
    private(set) var conflicts: ConflictList?

    /// The catalog of the running app, for the action library and the conflict warning.
    static var current: PresetCatalog?
    private(set) var source = Source.bundled
    private(set) var isRefreshing = false
    private(set) var lastError: String?

    private let log = Logger(subsystem: "me.raddatz.tapboard", category: "presets")
    private let bundled = Bundle.main.resourceURL?.appending(path: "presets")
    private let cache = URL.applicationSupportDirectory.appending(path: "tapboard/Preset Catalog")
    /// From Info.plist; the `presetsURL` default overrides it (a fork, or a local server in tests:
    /// `--args -presetsURL http://localhost:8765/`).
    let remote = (UserDefaults.standard.string(forKey: "presetsURL")
        ?? Bundle.main.object(forInfoDictionaryKey: "TapboardPresetsURL") as? String).flatMap(URL.init(string:))

    init() {
        if let cached = load(from: cache) {
            presets = withBundled(cached)
            let date = (try? cache.appending(path: "index.json").resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            source = .downloaded(date ?? .distantPast)
        } else if let bundled, let shipped = load(from: bundled) {
            presets = shipped
        }
        loadLists()
        Self.current = self
    }

    /// The lists from the last download, each file falling back to the copy in the app.
    private func loadLists() {
        var shortcuts: [String: AppShortcuts] = [:]
        var conflicts: ConflictList?
        for folder in [cache, bundled].compactMap({ $0 }) {
            guard let data = try? Data(contentsOf: folder.appending(path: "index.json")),
                  let index = try? PresetIndex.decode(data) else { continue }
            for file in index.appShortcuts ?? [] where shortcuts[file.path] == nil {
                if let text = verified(file, in: folder), let list = try? AppShortcuts(yaml: text) { shortcuts[file.path] = list }
            }
            if conflicts == nil, let file = index.conflicts, let text = verified(file, in: folder) {
                conflicts = try? ConflictList(yaml: text)
            }
        }
        appShortcuts = shortcuts.keys.sorted().compactMap { shortcuts[$0] }
        self.conflicts = conflicts
    }

    private func verified(_ file: PresetIndex.DataFile, in folder: URL) -> String? {
        guard PresetIndex.isSafe(file.path), let data = try? Data(contentsOf: folder.appending(path: file.path)),
              PresetIndex.hash([data]) == file.sha256 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    func preset(_ id: String) -> Preset? { presets.first { $0.id == id } }

    /// A preset that failed its check in the download (or is newer than the last one) still comes
    /// from the copy in the app.
    private func withBundled(_ downloaded: [Preset]) -> [Preset] {
        guard let bundled, let shipped = load(from: bundled) else { return downloaded }
        let ids = Set(downloaded.map(\.id))
        return (downloaded + shipped.filter { !ids.contains($0.id) }).sorted { $0.id < $1.id }
    }

    /// Reads a catalog folder: index.json plus the files it names, each checked against its hash.
    private func load(from folder: URL) -> [Preset]? {
        guard let data = try? Data(contentsOf: folder.appending(path: "index.json")),
              let index = try? PresetIndex.decode(data) else { return nil }
        return index.presets.compactMap { entry in
            guard !entry.files.isEmpty, entry.files.allSatisfy(PresetIndex.isSafe) else { return nil }
            let contents = entry.files.compactMap { try? Data(contentsOf: folder.appending(path: $0)) }
            guard contents.count == entry.files.count, PresetIndex.hash(contents) == entry.sha256,
                  let profile = try? Profile(yaml: String(decoding: contents[0], as: UTF8.self),
                                             file: folder.appending(path: entry.profileFile)) else { return nil }
            let names = entry.files.map { String($0.split(separator: "/").last ?? "") }
            return Preset(entry: entry, profile: profile, files: Array(zip(names, contents)).map { (name: $0, data: $1) })
        }
    }

    /// Fetches index.json and every preset whose hash changed, then switches to the new catalog.
    func refresh() async {
        guard let remote, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let session = URLSession(configuration: .ephemeral)
            let indexData = try await fetch(remote.appending(path: "index.json"), session: session)
            let index = try PresetIndex.decode(indexData)
            let staging = cache.deletingLastPathComponent().appending(path: "Preset Catalog.new")
            try? FileManager.default.removeItem(at: staging)
            for entry in index.presets {
                guard entry.files.allSatisfy(PresetIndex.isSafe) else { continue }
                var contents: [Data] = []
                for path in entry.files {
                    // Unchanged files come from the last download instead of the network.
                    if let old = try? Data(contentsOf: cache.appending(path: path)),
                       preset(entry.id)?.entry.sha256 == entry.sha256 {
                        contents.append(old)
                    } else {
                        contents.append(try await fetch(remote.appending(path: path), session: session))
                    }
                }
                guard PresetIndex.hash(contents) == entry.sha256 else {
                    log.error("preset \(entry.id, privacy: .public): hash mismatch, skipped")
                    continue
                }
                for (path, data) in zip(entry.files, contents) {
                    let file = staging.appending(path: path)
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: file)
                }
            }
            for file in index.dataFiles where PresetIndex.isSafe(file.path) {
                let data: Data
                if let old = try? Data(contentsOf: cache.appending(path: file.path)), PresetIndex.hash([old]) == file.sha256 {
                    data = old
                } else {
                    data = try await fetch(remote.appending(path: file.path), session: session)
                }
                guard PresetIndex.hash([data]) == file.sha256 else {
                    log.error("list \(file.path, privacy: .public): hash mismatch, skipped")
                    continue
                }
                let target = staging.appending(path: file.path)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: target)
            }
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            try indexData.write(to: staging.appending(path: "index.json"))
            guard let fresh = load(from: staging) else { throw URLError(.cannotParseResponse) }
            try? FileManager.default.removeItem(at: cache)
            try FileManager.default.moveItem(at: staging, to: cache)
            let old = presets
            presets = withBundled(load(from: cache) ?? fresh)
            loadLists()
            for preset in presets {
                if let before = old.first(where: { $0.id == preset.id }), before.entry.sha256 != preset.entry.sha256 {
                    onUpdate?(preset.id, before.profile, preset.profile)
                }
            }
            onChange?()
            source = .downloaded(Date())
            lastError = nil
            log.info("preset catalog: \(fresh.count) presets from GitHub")
        } catch {
            lastError = error.localizedDescription
            log.info("preset catalog not refreshed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func fetch(_ url: URL, session: URLSession) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("tapboard", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 1_000_000 else { throw URLError(.badServerResponse) }
        return data
    }

    // MARK: Switched on and held

    /// Called after a refresh with each preset whose version changed: old, new.
    @ObservationIgnored var onUpdate: ((String, Profile, Profile) -> Void)?
    /// Called after a refresh changed the catalog.
    @ObservationIgnored var onChange: (() -> Void)?

    private let pinnedRoot = URL.applicationSupportDirectory.appending(path: "tapboard/Pinned Presets")

    /// The profile of a switched-on preset: the held version if there is one, else the catalog's.
    func profile(for id: String, pinned: String?) -> Profile? {
        if let pinned, pinned != preset(id)?.entry.sha256, let held = held(id), held.entry.sha256 == pinned { return held.profile }
        return preset(id)?.profile
    }

    /// The version kept for a held preset (Application Support/tapboard/Pinned Presets/<id>/).
    func held(_ id: String) -> Preset? {
        let folder = pinnedRoot.appending(path: id)
        guard let data = try? Data(contentsOf: folder.appending(path: "entry.json")),
              let entry = try? JSONDecoder().decode(PresetIndex.Entry.self, from: data),
              entry.files.allSatisfy(PresetIndex.isSafe) else { return nil }
        let names = entry.files.map { String($0.split(separator: "/").last ?? "") }
        let contents = names.compactMap { try? Data(contentsOf: folder.appending(path: $0)) }
        guard contents.count == names.count, PresetIndex.hash(contents) == entry.sha256,
              let profile = try? Profile(yaml: String(decoding: contents[0], as: UTF8.self), file: folder.appending(path: names[0]))
        else { return nil }
        return Preset(entry: entry, profile: profile, files: Array(zip(names, contents)).map { (name: $0, data: $1) })
    }

    /// Keeps the catalog's current version of a preset; returns its hash.
    func pin(_ id: String) throws -> String {
        guard let preset = preset(id) else { throw CocoaError(.fileNoSuchFile) }
        let folder = pinnedRoot.appending(path: id)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, data) in preset.files { try data.write(to: folder.appending(path: name)) }
        try JSONEncoder().encode(preset.entry).write(to: folder.appending(path: "entry.json"))
        return preset.entry.sha256
    }

    func unpin(_ id: String) {
        try? FileManager.default.removeItem(at: pinnedRoot.appending(path: id))
    }

    /// The commands and scripts a preset would run, shown before it is added.
    static func code(of preset: Preset) -> [String] {
        preset.profile.layout.actions.compactMap { action in
            switch action {
            case let .shell(command): String(localized: "zsh: \(command)")
            case let .appleScript(source): String(localized: "AppleScript: \(source)")
            case let .script(source): String(localized: "JavaScript: \(source.split(separator: "\n").first ?? "")…")
            default: nil
            }
        } + preset.files.dropFirst().map { String(localized: "Script file: \($0.name)") }
    }
}
