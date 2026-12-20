import AppKit
import Profiles
import TapboardCore

/// Presets as a layer (CONCEPT.md "Presets"): a switched-on preset follows the catalog and applies
/// like a profile; changing it writes a profile with `extends: preset:<id>` that holds only the
/// changed zones, so updates still reach the rest. A preset can be held at one version. When an
/// update changes a zone the user changed too, a notice asks which to keep.
extension EdgeEngine {
    enum PresetState: Equatable {
        case off
        /// `held`: kept at one version; `newer`: the catalog has another.
        case on(held: Bool, newer: Bool)
        /// The user has a profile of their own for the preset's app.
        case ownProfile(URL)
    }

    func activePresetProfiles() -> [String: Profile] {
        var layer: [String: Profile] = [:]
        for id in settings.activePresets {
            layer[id] = presets.profile(for: id, pinned: settings.pinnedPresets[id])
        }
        return layer
    }

    func state(of preset: PresetCatalog.Preset) -> PresetState {
        if settings.activePresets.contains(preset.id) {
            let held = settings.pinnedPresets[preset.id]
            return .on(held: held != nil, newer: held.map { $0 != preset.entry.sha256 } ?? false)
        }
        if preset.entry.isForApps,
           let own = profiles.library.profiles.first(where: { profile in
               profile.presetID == nil && profile.match.contains { id in preset.entry.apps.contains { $0.lowercased() == id.lowercased() } }
           }), let file = own.file {
            return .ownProfile(file)
        }
        return .off
    }

    func activate(_ id: String) {
        guard !settings.activePresets.contains(id) else { return }
        settings.activePresets.append(id)
    }

    /// Switches a preset off. Profiles built on it stay and use the standard layout instead.
    func deactivate(_ id: String) {
        settings.activePresets.removeAll { $0 == id }
        settings.pinnedPresets[id] = nil
        presets.unpin(id)
        presetNotices[id] = nil
    }

    /// Keeps the catalog's current version (also "Update" of a held preset: hold the newer one).
    func hold(_ id: String) {
        let before = presets.profile(for: id, pinned: settings.pinnedPresets[id])
        guard let sha = try? presets.pin(id) else { return }
        settings.pinnedPresets[id] = sha
        if let before, let after = presets.preset(id)?.profile { noteUpdate(of: id, from: before, to: after) }
    }

    /// Follows the catalog again.
    func follow(_ id: String) {
        let before = presets.profile(for: id, pinned: settings.pinnedPresets[id])
        settings.pinnedPresets[id] = nil
        presets.unpin(id)
        if let before, let after = presets.preset(id)?.profile { noteUpdate(of: id, from: before, to: after) }
    }

    /// The user's own profile for the app builds on the preset: its zones stay, the rest comes from
    /// the preset.
    func build(_ file: URL, on id: String) throws {
        guard var profile = profiles.profile(at: file) else { return }
        profile.extends = ProfileLibrary.extends(preset: id)
        try profiles.save(profile)
        activate(id)
    }

    /// The first change to a switched-on preset: a profile on top of it with only the changed
    /// zones. Returns its file.
    func customize(_ id: String, to layout: Layout) throws -> URL? {
        guard let preset = profiles.library.presets[id] else { return nil }
        let inherited = profiles.library.inherited(by: preset, base: baseLayout)
        let overlay = layout.overlay(onto: preset.layout, resolvedBase: inherited)
        guard !overlay.parts.isEmpty else { return nil }
        return try profiles.save(Profile(name: preset.name, match: preset.match, extends: ProfileLibrary.extends(preset: id), layout: overlay))
    }

    /// A preset moved from `old` to `new`: zones it changed that a profile on top sets itself.
    func noteUpdate(of id: String, from old: Profile, to new: Profile) {
        guard settings.activePresets.contains(id) else { return }
        let mine = profiles.library.covering(id).reduce(into: Set<LayoutPart>()) { $0.formUnion($1.layout.parts) }
        let hit = new.layout.changedParts(from: old.layout).intersection(mine)
        guard !hit.isEmpty else { return }
        var notices = presetNotices[id] ?? [:]
        for part in hit where notices[part.key] == nil { notices[part.key] = part.describe(in: old.layout, apps: old.match) }
        presetNotices[id] = notices
    }

    /// The notice for one part: take the preset's zone (drop mine) or keep mine.
    func resolveNotice(_ part: LayoutPart, of id: String, in profile: Profile, takePreset: Bool) {
        if takePreset, var mine = profiles.profile(at: profile.file ?? URL(fileURLWithPath: "/")) {
            mine.layout.clear(part)
            _ = try? profiles.save(mine)
        }
        presetNotices[id]?[part.key] = nil
        if presetNotices[id]?.isEmpty == true { presetNotices[id] = nil }
    }

    /// Once: presets added before they were a layer were copies in the profiles folder. A copy
    /// becomes a switched-on preset plus a profile with only the zones that differ from it; a copy
    /// without changes goes to the Trash.
    func migrateCopiedPresets() {
        let key = "presetLayerMigrated"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        defer {
            UserDefaults.standard.set(true, forKey: key)
            UserDefaults.standard.removeObject(forKey: "installedPresets")
        }
        let installed = UserDefaults.standard.dictionary(forKey: "installedPresets") as? [String: String] ?? [:]
        var changed = false
        for preset in presets.presets {
            let fileName = preset.files[0].name
            guard let copy = profiles.library.profiles.first(where: { profile in
                profile.presetID == nil && profile.extends.lowercased() == "default"
                    && (profile.file?.lastPathComponent == fileName && installed[preset.id] != nil
                        || profile.name == preset.profile.name && Set(profile.match) == Set(preset.profile.match))
            }), let file = copy.file else { continue }
            let overlay = copy.layout.overlay(onto: preset.profile.layout, resolvedBase: baseLayout)
            do {
                try FileManager.default.trashItem(at: file, resultingItemURL: nil)
                if !overlay.parts.isEmpty {
                    var mine = copy
                    mine.extends = ProfileLibrary.extends(preset: preset.id)
                    mine.layout = overlay
                    try mine.yaml.write(to: file, atomically: true, encoding: .utf8)
                }
                if !settings.activePresets.contains(preset.id) { settings.activePresets.append(preset.id) }
                changed = true
            } catch {
                continue
            }
        }
        if changed { profiles.reload() }
    }
}

extension Profile {
    /// Everything a search can find a profile or preset by: its name, its apps' names, and every
    /// zone in words ("Blade", "Volume", "Top left corner").
    @MainActor
    var searchText: String {
        let zones = layout.parts.map { "\($0.title) \($0.describe(in: layout, apps: match))" }
        // The actions as written, so "mail" finds `shell: open -a Mail` and a shortcut by its name.
        let actions = layout.actions.map(\.yaml)
        return ([name] + match.map(AppPicker.name(of:)) + match + zones + actions).joined(separator: " ").lowercased()
    }

    /// Whether every word of the query is somewhere in `searchText`.
    @MainActor
    func matches(search query: String) -> Bool {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return true }
        let text = searchText
        return words.allSatisfy { text.contains($0) }
    }
}

extension LayoutPart {
    var title: String {
        switch self {
        case let .edge(edge): edge.title
        case let .corner(corner): String(localized: "\(corner.title) corner")
        case let .glyph(letter): String(localized: "Letter \(letter)")
        case .pages: String(localized: "Control desk pages")
        }
    }

    /// What a layout says about this part, in words; keys by the names the apps' shortcut lists
    /// give them ("Blade" rather than ⌘B).
    @MainActor
    func describe(in layout: Layout, apps: [String] = []) -> String {
        func name(_ action: Action) -> String { AppSuggestions.name(of: action, apps: apps) ?? action.displayName }
        switch self {
        case let .edge(edge):
            guard let zone = layout.edges[edge] else { return String(localized: "Not set") }
            return zone.describe(on: edge) { zone in
                switch zone {
                case let .stepper(forward, backward, _): String(localized: "Steps: \(name(backward)) ↔ \(name(forward))")
                case let .swipe(forward, backward, _): String(localized: "Swipe: \(name(backward)) ↔ \(name(forward))")
                default: zone.label
                }
            } ?? String(localized: "Off")
        case let .corner(corner):
            guard let zone = layout.corners[corner] else { return String(localized: "Not set") }
            var parts: [String] = []
            if let tap = zone.tap { parts.append(String(localized: "Tap: \(name(tap))")) }
            if let double = zone.double { parts.append(String(localized: "Double tap: \(name(double))")) }
            if let long = zone.long { parts.append(String(localized: "Long press: \(name(long))")) }
            if let hold = zone.hold { parts.append(String(localized: "Hold: \(name(.key(hold)))")) }
            if !zone.patterns.isEmpty { parts.append(zone.patterns.count == 1 ? String(localized: "1 rhythm") : String(localized: "\(zone.patterns.count) rhythms")) }
            return parts.isEmpty ? String(localized: "Nothing") : parts.joined(separator: " · ")
        case let .glyph(letter): return layout.glyphs[letter].map(name) ?? String(localized: "Not set")
        case .pages: return layout.pages.isEmpty ? String(localized: "Not set") : (layout.pages.count == 1 ? String(localized: "1 page") : String(localized: "\(layout.pages.count) pages"))
        }
    }
}

extension EdgeEngine {
    /// `--selftest-preset-layer`: the layer's file and settings paths in a temporary profiles folder;
    /// everything it changes is put back at the end.
    func selfTestPresetLayer() {
        let original = settings
        let defaults = UserDefaults.standard
        let migrated = defaults.bool(forKey: "presetLayerMigrated")
        let folder = FileManager.default.temporaryDirectory.appending(path: "tapboard-layer-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func say(_ text: String) { print("selftest-layer: \(text)") }
        defer {
            settings = original
            presetNotices = [:]
            for id in ["davinci-resolve", "zoom"] { presets.unpin(id) }
            defaults.set(migrated, forKey: "presetLayerMigrated")
            try? FileManager.default.removeItem(at: folder)
            say("restored")
        }
        guard let resolve = presets.preset("davinci-resolve") else { return say("no davinci-resolve preset") }
        settings.profilesFolder = folder.path
        settings.activePresets = []
        settings.pinnedPresets = [:]

        // 1. A copy from before the layer, with the right edge changed.
        var copy = resolve.profile
        copy.file = nil
        copy.layout.edges[.right] = .level(.volume)
        try? copy.yaml.write(to: folder.appending(path: "davinci-resolve.yaml"), atomically: true, encoding: .utf8)
        defaults.set(["davinci-resolve": resolve.entry.sha256], forKey: "installedPresets")
        defaults.set(false, forKey: "presetLayerMigrated")
        profiles.reload()
        migrateCopiedPresets()
        let mine = profiles.library.profiles.first
        say("migrated: active \(settings.activePresets), profile extends \(mine?.extends ?? "-"), parts \(mine?.layout.parts.map(\.key).sorted() ?? [])")
        let resolved = profiles.library.layout(for: "com.blackmagic-design.DaVinciResolve", base: baseLayout)
        say("resolved: right \(resolved.layout.zone(.right)), bottom from preset \(resolved.layout.zone(.bottom) == resolve.profile.layout.edges[.bottom])")

        // 2. Held, then an update that changes the right edge too.
        hold("davinci-resolve")
        say("held: \(settings.pinnedPresets["davinci-resolve"] == resolve.entry.sha256), held copy readable \(presets.held("davinci-resolve") != nil)")
        var newer = resolve.profile
        newer.layout.edges[.right] = .level(.keyboardLight)
        newer.layout.edges[.top] = .level(.brightness)
        noteUpdate(of: "davinci-resolve", from: resolve.profile, to: newer)
        say("notices: \(presetNotices["davinci-resolve"] ?? [:])")
        if let mine { resolveNotice(.edge(.right), of: "davinci-resolve", in: mine, takePreset: true) }
        say("took the preset's: parts now \(profiles.library.profiles.first?.layout.parts.map(\.key).sorted() ?? []), notices \(presetNotices)")

        // 3. A first change to a preset nobody changed yet.
        activate("zoom")
        if let zoom = profiles.library.presets["zoom"] {
            var changed = zoom.layout
            changed.edges[.left] = .level(.volume)
            let file = try? customize("zoom", to: changed)
            let made = file.flatMap { profiles.profile(at: $0) }
            say("customized zoom: \(file?.lastPathComponent ?? "-"), extends \(made?.extends ?? "-"), parts \(made?.layout.parts.map(\.key).sorted() ?? [])")
            say("standalone presets now \(profiles.library.standalonePresets.map(\.id))")
        }
    }
}
