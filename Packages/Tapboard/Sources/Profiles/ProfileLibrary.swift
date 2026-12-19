import Foundation
import TapboardCore

/// Every profile in the profiles folder, and which one applies to the frontmost app.
public struct ProfileLibrary: Sendable {
    public var profiles: [Profile]
    /// Files that could not be read at all, with the reason.
    public var failures: [(file: String, reason: String)]

    public init(profiles: [Profile] = [], failures: [(file: String, reason: String)] = []) {
        self.profiles = profiles
        self.failures = failures
    }

    /// `~/Library/Application Support/tapboard/Profiles` (CONCEPT.md "Profiles").
    public static var defaultFolder: URL {
        URL.applicationSupportDirectory.appending(path: "tapboard/Profiles", directoryHint: .isDirectory)
    }

    /// Reads every `.yaml`/`.yml` file in `folder`.
    public static func load(from folder: URL) -> ProfileLibrary {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var library = ProfileLibrary()
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where ["yaml", "yml"].contains(file.pathExtension.lowercased()) {
            do {
                library.profiles.append(try Profile(yaml: String(contentsOf: file, encoding: .utf8), file: file))
            } catch {
                library.failures.append((file.lastPathComponent, "\(error)"))
            }
        }
        return library
    }

    /// Presets the user switched on, by catalog id (presets/README.md). They are not files in the
    /// folder: they follow the catalog, and a profile changes them with `extends: preset:<id>`.
    public var presets: [String: Profile] = [:]

    /// The `extends:` value that builds on a preset.
    public static func extends(preset id: String) -> String { "preset:\(id)" }

    /// Presets no profile builds on: they apply by themselves.
    public var standalonePresets: [(id: String, profile: Profile)] {
        presets.keys.sorted().filter { covering($0).isEmpty }.map { ($0, presets[$0]!) }
    }

    /// The profiles that build on a preset.
    public func covering(_ presetID: String) -> [Profile] {
        profiles.filter { $0.presetID == presetID }
    }

    /// The profile for an app, by bundle identifier (case doesn't matter): a profile in the folder
    /// first, then a preset that applies by itself.
    public func profile(for bundleID: String?) -> Profile? {
        guard let id = bundleID?.lowercased() else { return nil }
        func matches(_ profile: Profile) -> Bool { profile.match.contains { $0.lowercased() == id } }
        return profiles.first(where: matches) ?? standalonePresets.map(\.profile).first(where: matches)
    }

    /// Profiles with `match: "*"`: they apply in every app, on top of the Layout tab and below an
    /// app's own profile (a Pomodoro corner, Home Assistant on an edge): presets that apply by
    /// themselves first, then the folder's in file order. A global profile that builds on a preset
    /// brings the preset's zones along.
    public var globalProfiles: [Profile] {
        standalonePresets.map(\.profile).filter { $0.match.contains("*") } + profiles.filter { $0.match.contains("*") }
    }

    /// What a profile builds on, nearest first: its `extends` chain, without the profile itself.
    /// A missing or circular `extends` stops the chain.
    public func parents(of profile: Profile) -> [Profile] {
        var chain = [profile]
        var next = profile.extends
        while next.lowercased() != "default", chain.count < 8, let parent = self.profile(named: next), !chain.contains(parent) {
            chain.append(parent)
            next = parent.extends
        }
        return Array(chain.dropFirst())
    }

    /// A profile by name, or a switched-on preset by `preset:<id>`.
    public func profile(named name: String) -> Profile? {
        if let id = Profile.presetID(in: name) { return presets[id] }
        return profiles.first { $0.name.lowercased() == name.lowercased() }
    }

    /// The layout a profile's unset zones come from: `base`, the global profiles (except itself),
    /// then what it builds on.
    public func inherited(by profile: Profile, base: Layout) -> Layout {
        let globals = globalProfiles.filter { $0 != profile }
        let start = globals.reduce(base) { resolved($0, with: $1) }
        return parents(of: profile).reversed().reduce(start) { $0.overlaid(with: $1.layout) }
    }

    private func resolved(_ base: Layout, with profile: Profile) -> Layout {
        (parents(of: profile).reversed() + [profile]).reduce(base) { $0.overlaid(with: $1.layout) }
    }

    /// The layout for an app: `base` (the Layout tab), the global profiles, then the app profile's
    /// `extends` chain, then the profile itself.
    public func layout(for bundleID: String?, base: Layout) -> (layout: Layout, profile: Profile?) {
        let globals = globalProfiles
        let base = globals.reduce(base) { resolved($0, with: $1) }
        guard let profile = profile(for: bundleID) else { return (base, globals.first) }
        return (resolved(base, with: profile), profile)
    }
}

extension Profile {
    /// The preset this profile builds on (`extends: preset:<id>`).
    public var presetID: String? { Profile.presetID(in: extends) }

    static func presetID(in extends: String) -> String? {
        let prefix = "preset:"
        guard extends.lowercased().hasPrefix(prefix) else { return nil }
        let id = String(extends.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        return id.isEmpty ? nil : id
    }
}
