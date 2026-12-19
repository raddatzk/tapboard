import AppKit
import Observation
import os
import Profiles
import TapboardCore

/// The profiles folder and the frontmost app (CONCEPT.md "App-aware profiles"): reloads the
/// profiles when a file in the folder changes, and tells the engine when the layout to use changed.
@MainActor
@Observable
final class ProfileManager {
    private(set) var library = ProfileLibrary()
    private(set) var frontmostBundleID: String?
    private(set) var frontmostName: String?
    private(set) var folder = ProfileLibrary.defaultFolder

    /// Called when the profiles or the frontmost app changed.
    @ObservationIgnored var onChange: (() -> Void)?
    /// The switched-on presets (PresetLayer.swift), set into the library on every reload.
    @ObservationIgnored var presetLayer: (() -> [String: Profile])?

    @ObservationIgnored private var folderSource: DispatchSourceFileSystemObject?
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "me.raddatz.tapboard", category: "profiles")

    func start(folder custom: URL? = nil) {
        folder = custom ?? ProfileLibrary.defaultFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        reload()
        watchFolder()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.bundleIdentifier, name = app?.localizedName
            MainActor.assumeIsolated { self.frontmostChanged(id, name) }
        }
        let app = NSWorkspace.shared.frontmostApplication
        frontmostChanged(app?.bundleIdentifier, app?.localizedName)
    }

    /// The layout for the frontmost app on top of `base` (the Layout tab), and the profile used.
    func layout(base: Layout) -> (layout: Layout, profile: Profile?) {
        library.layout(for: frontmostBundleID, base: base)
    }

    func reload() {
        var loaded = ProfileLibrary.load(from: folder)
        loaded.presets = presetLayer?() ?? [:]
        library = loaded
        log.info("\(self.library.profiles.count) profile(s), \(self.library.failures.count) unreadable")
        onChange?()
    }

    /// Switches to another folder (e.g. one in iCloud Drive); nil: the default folder.
    func use(folder custom: URL?) {
        let next = custom ?? ProfileLibrary.defaultFolder
        guard next.standardizedFileURL != folder.standardizedFileURL else { return }
        folderSource?.cancel()
        folderSource = nil
        folder = next
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        reload()
        watchFolder()
    }

    /// Copies profiles and scripts (`.yaml`, `.yml`, `.js`, also inside folders) into the profiles
    /// folder; a file that exists already is kept and the copy gets a number. Returns the names copied.
    func importFiles(_ urls: [URL]) -> [String] {
        let fm = FileManager.default
        var files: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                files += (fm.enumerator(at: url, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            } else {
                files.append(url)
            }
        }
        var copied: [String] = []
        for file in files where Self.importable.contains(file.pathExtension.lowercased()) {
            let stem = file.deletingPathExtension().lastPathComponent, ext = file.pathExtension
            var target = folder.appending(path: file.lastPathComponent)
            var n = 2
            while fm.fileExists(atPath: target.path) {
                // The same file again: nothing to do.
                if fm.contentsEqual(atPath: target.path, andPath: file.path) { target = URL(fileURLWithPath: "/dev/null"); break }
                target = folder.appending(path: "\(stem) \(n).\(ext)")
                n += 1
            }
            guard target.path != "/dev/null" else { continue }
            if (try? fm.copyItem(at: file, to: target)) != nil { copied.append(target.lastPathComponent) }
        }
        reload()
        return copied
    }

    static let importable: Set<String> = ["yaml", "yml", "js"]

    /// The files that make up a profile: its YAML and the scripts it loads with `jsFile:`.
    func files(of profile: Profile) -> [URL] {
        guard let file = profile.file else { return [] }
        return [file] + profile.scriptFiles.map { folder.appending(path: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func revealFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    /// For `--selftest-profiles`: the bundled presets in memory and a pretend frontmost app.
    func simulate(library: ProfileLibrary, frontmost: String?) {
        self.library = library
        frontmostBundleID = frontmost
        frontmostName = frontmost
        onChange?()
    }

    private func frontmostChanged(_ id: String?, _ name: String?) {
        guard id != Bundle.main.bundleIdentifier else { return } // our own windows keep the app's layout
        guard id != frontmostBundleID else { return }
        frontmostBundleID = id
        frontmostName = name
        onChange?()
    }

    /// Editors save by replacing the file, which changes the folder; coalesced, then reloaded.
    private func watchFolder() {
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        folderSource = source
    }

    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.reload()
        }
    }
}
