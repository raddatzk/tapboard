import AppKit
import Profiles
import SwiftUI
import TapboardCore
import UniformTypeIdentifiers

/// The app's own window (CONCEPT.md "Settings and zone editor"): the standard layout and the
/// profiles in a sidebar, the trackpad of the one selected with its zones, letters and the second
/// trackpad's pages. Settings (⌘,) keep the switches, tuning and diagnostics.
@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    private let engine: EdgeEngine

    init(engine: EdgeEngine) {
        self.engine = engine
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "tapboard"
        window.contentView = NSHostingView(rootView: MainView(engine: engine, profiles: engine.profiles))
        window.setFrameAutosaveName("Main")
        if window.frame.origin == .zero { window.center() }
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// While the window is open, tapboard is a regular app: Dock icon, ⌘-Tab, its own menu bar.
    override func showWindow(_ sender: Any?) {
        NSApp.setActivationPolicy(.regular)
        engine.viewers.insert("main")
        super.showWindow(sender)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        engine.viewers.remove("main")
        NSApp.setActivationPolicy(.accessory)
    }
}

struct MainView: View {
    @Bindable var engine: EdgeEngine
    let profiles: ProfileManager
    @State private var selection: LayoutTarget? = .standard
    @State private var message: String?
    @State private var showsGallery = false
    @State private var showsAppChooser = false
    @State private var search = ""

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            if let current = selection {
                LayoutPage(engine: engine, profiles: profiles, target: current) { selection = $0 }
                    .id(current)
            } else {
                ContentUnavailableView("Choose a layout", systemImage: "hand.point.up.left")
            }
        }
        .frame(minWidth: 980, minHeight: 640)
        .onChange(of: profiles.library.profiles.compactMap(\.file)) { _, files in
            // A profile deleted or renamed outside the app.
            if case let .profile(file) = selection, !files.contains(file) { selection = .standard }
        }
        .onChange(of: engine.settings.activePresets) { _, active in
            if case let .preset(id) = selection, !active.contains(id) { selection = .standard }
        }
        .sheet(isPresented: $showsGallery) {
            PresetGallery(engine: engine, profiles: profiles) { target in
                showsGallery = false
                if let target { selection = target }
            }
        }
        .sheet(isPresented: $showsAppChooser) {
            AppChooser { app in
                showsAppChooser = false
                guard let app else { return }
                do { selection = .profile(try profiles.create(name: app.name, match: [app.bundleID])) } catch {
                    message = String(localized: "Could not create the profile: \(error.localizedDescription)")
                }
            }
        }
    }

    private var groups: [(title: String, profiles: [Profile], presets: [(id: String, profile: Profile)])] {
        let all = profiles.library.profiles.filter { $0.file != nil && $0.matches(search: search) }
        let presets = profiles.library.standalonePresets.filter { $0.profile.matches(search: search) }
        return [
            (String(localized: "All Apps"), all.filter { $0.match.contains("*") }, presets.filter { $0.profile.match.contains("*") }),
            (String(localized: "Apps"), all.filter { !$0.match.isEmpty && !$0.match.contains("*") }, presets.filter { !$0.profile.match.contains("*") }),
            (String(localized: "Building Blocks"), all.filter(\.match.isEmpty), []),
        ].filter { !$0.1.isEmpty || !$0.2.isEmpty }
    }

    private var sidebar: some View {
        List(selection: $selection) {
            if search.isEmpty || Profile(name: "Standard", layout: engine.baseLayout).matches(search: search) {
                Section("Layout") {
                    Label("Standard", systemImage: "hand.point.up.left.fill").tag(LayoutTarget.standard)
                }
            }
            if !search.isEmpty && groups.isEmpty {
                Text("Nothing matches “\(search)”.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.profiles, id: \.file) { profile in
                        ProfileRow(profile: profile, inUse: profile == engine.activeProfile,
                                   note: profile.presetID.map { id in engine.presetNotices[id] != nil ? String(localized: "Preset changed a zone of yours") : String(localized: "Preset + your changes") },
                                   attention: profile.presetID.map { engine.presetNotices[$0] != nil } ?? false)
                            .tag(LayoutTarget.profile(profile.file!))
                    }
                    ForEach(group.presets, id: \.id) { preset in
                        ProfileRow(profile: preset.profile, inUse: preset.profile == engine.activeProfile,
                                   note: engine.settings.pinnedPresets[preset.id] != nil ? String(localized: "Preset, held at a version") : String(localized: "Preset"))
                            .tag(LayoutTarget.preset(preset.id))
                    }
                }
            }
            if search.isEmpty && profiles.library.profiles.isEmpty && profiles.library.presets.isEmpty {
                Section("Profiles") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Profiles change zones for one app, or for all apps.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Browse Presets…") { showsGallery = true }
                    }
                    .padding(.vertical, 4)
                }
            }
            if !profiles.library.failures.isEmpty {
                Section("Unreadable") {
                    ForEach(profiles.library.failures, id: \.file) { failure in
                        Label(failure.file, systemImage: "xmark.octagon")
                            .foregroundStyle(.red)
                            .help(failure.reason)
                            .contextMenu {
                                Button("Edit as File") { NSWorkspace.shared.open(profiles.folder.appending(path: failure.file)) }
                            }
                    }
                }
            }
        }
        .searchable(text: $search, placement: .sidebar, prompt: "Profiles, apps, actions")
        .safeAreaInset(edge: .bottom) { sidebarBar }
        .dropDestination(for: URL.self) { urls, _ in
            report(profiles.importFiles(urls))
            return true
        }
    }

    private var sidebarBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let message {
                Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            HStack(spacing: 4) {
                Menu {
                    Button("New Profile for an App…") { showsAppChooser = true }
                    Button("New Profile for All Apps") {
                        if let file = try? profiles.create(name: String(localized: "All Apps"), match: ["*"]) { selection = .profile(file) }
                    }
                    Divider()
                    Button("Browse Presets…") { showsGallery = true }
                    Button("Import…") { importFiles() }
                } label: {
                    Image(systemName: "plus")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("New profile, presets, import")
                Menu {
                    Button("Show in Finder") { profiles.revealFolder() }
                    Button("Choose Folder…") { chooseFolder() }
                    if engine.settings.profilesFolder != nil {
                        Button("Use the Default Folder") { engine.settings.profilesFolder = nil }
                    }
                    Button("Reload") { profiles.reload() }
                } label: {
                    Image(systemName: "folder")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Profiles folder: \(profiles.folder.path(percentEncoded: false))")
                Spacer()
                Button("Presets") { showsGallery = true }
                    .buttonStyle(.borderless)
                    .font(.callout)
            }
            .menuStyle(.borderlessButton)
        }
        .padding(10)
    }

    private func importFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.yaml, .javaScript, .folder]
        panel.message = String(localized: "Choose profiles, scripts or a preset folder to copy into the profiles folder.")
        guard panel.runModal() == .OK else { return }
        report(profiles.importFiles(panel.urls))
    }

    private func report(_ copied: [String]) {
        message = copied.isEmpty ? String(localized: "Nothing new to import.") : String(localized: "Imported \(copied.joined(separator: ", ")).")
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = profiles.folder
        panel.message = String(localized: "Choose the folder tapboard reads profiles from. A folder in iCloud Drive keeps them in sync between Macs.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        engine.settings.profilesFolder = url.path(percentEncoded: false)
    }
}

/// A profile in the sidebar: its app's icon, name, and what it applies to.
struct ProfileRow: View {
    let profile: Profile
    let inUse: Bool
    /// Instead of the apps: "Preset", "Preset + your changes".
    var note: String?
    var attention = false

    var body: some View {
        HStack(spacing: 8) {
            AppIcon(bundleIDs: profile.match).frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(profile.name).lineLimit(1)
                Text(note ?? subtitle).font(.caption).foregroundStyle(attention ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).lineLimit(1)
            }
            Spacer()
            if note != nil {
                Image(systemName: "shippingbox").font(.caption).foregroundStyle(.secondary).help("From the preset catalog")
            }
            if !profile.warnings.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("\(profile.warnings.count) warning(s)")
            }
            if inUse { Circle().fill(.green).frame(width: 7, height: 7).help("In use now") }
        }
    }

    private var subtitle: String {
        if profile.match.contains("*") { return String(localized: "All apps") }
        if profile.match.isEmpty { return String(localized: "No app (for extends:)") }
        return profile.match.map(AppPicker.name(of:)).joined(separator: ", ")
    }
}

struct AppIcon: View {
    let bundleIDs: [String]

    var body: some View {
        if bundleIDs.contains("*") {
            Image(systemName: "square.grid.2x2").foregroundStyle(.secondary)
        } else if let url = bundleIDs.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
        } else {
            Image(systemName: "app.dashed").foregroundStyle(.secondary)
        }
    }
}

enum AppPicker {
    struct App {
        let name: String
        let bundleID: String
    }

    /// Asks for an app in /Applications.
    @MainActor
    static func choose() -> App? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.message = String(localized: "Choose the app this profile is for.")
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        return App(name: name, bundleID: id)
    }

    /// An app's name by bundle identifier, or the identifier if it isn't installed.
    static func name(of bundleID: String) -> String {
        guard bundleID != "*" else { return "All apps" }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

/// One layout: its header, a pad switcher, the trackpad (or the control desk's pages, or the
/// letters), the activity timeline, and the selected zone in the inspector.
struct LayoutPage: View {
    @Bindable var engine: EdgeEngine
    let profiles: ProfileManager
    let target: LayoutTarget
    let select: (LayoutTarget) -> Void

    enum Part: Hashable {
        /// A trackpad with edges and corners; nil: the built-in one.
        case shared(UInt64?)
        /// The pages of a control desk; nil: planned, no dedicated pad connected.
        case desk(UInt64?)
        case letters
    }

    @State private var part: Part = .shared(nil)
    @State private var selection: ZoneID?
    @State private var openGlyph: GlyphItem?
    /// A change waiting for "Save without comments?".
    @State private var pending: Profile?
    @State private var confirmedFiles: Set<URL> = []
    @State private var confirmRestore = false
    @State private var error: String?
    @State private var lastUndo: (zone: ZoneID?, date: Date)?
    @AppStorage("showsActivity") private var showsActivity = true
    @Environment(\.undoManager) private var undoManager

    struct GlyphItem: Identifiable {
        let letter: String
        let isNew: Bool
        var id: String { letter }
    }

    private var profile: Profile? {
        switch target {
        case .standard: nil
        case let .profile(file): profiles.profile(at: file)
        case let .preset(id): profiles.library.presets[id]
        }
    }

    /// The zones this layout sets.
    private var layout: TapboardCore.Layout {
        switch target {
        case .standard: engine.baseLayout
        case .profile, .preset: profile?.layout ?? TapboardCore.Layout()
        }
    }

    /// Where unset zones come from: the standard layout, global profiles and what it builds on.
    private var base: TapboardCore.Layout? {
        guard let profile else { return nil }
        return profiles.library.inherited(by: profile, base: engine.baseLayout)
    }

    /// The name for "Use …" and "from …".
    private var inheritedName: String {
        guard let profile, case .profile = target else { return String(localized: "Standard") }
        if let parent = profiles.library.parents(of: profile).first {
            return profile.presetID != nil ? String(localized: "Preset") : parent.name
        }
        return String(localized: "Standard")
    }
    private var apps: [String] { profile?.match ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                padBar
                switch part {
                case .shared: trackpad
                case .desk: desk
                case .letters: letters
                }
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
        }
        .navigationTitle(profile?.name ?? String(localized: "Standard"))
        .inspector(isPresented: Binding { selection != nil && isShared } set: { if !$0 { selection = nil } }) {
            if let selection { inspector(selection) }
        }
        .inspectorColumnWidth(min: 320, ideal: 360, max: 460)
        .environment(\.inheritedFrom, inheritedName)
        .sheet(item: $openGlyph) { item in
            GlyphSheet(letter: item.letter, action: layout.glyphs[item.letter] ?? .builtin(.playPause),
                       taken: Set(layout.glyphs.keys), isNew: item.isNew, engine: engine) { letter, action in
                change(nil) { $0.glyphs[letter] = action }
            }
        }
        .alert("Save without the comments?", isPresented: Binding { pending != nil } set: { if !$0 { pending = nil } }) {
            Button("Save") {
                if let pending, let file = pending.file { confirmedFiles.insert(file); write(pending) }
                pending = nil
            }
            Button("Edit as File") {
                if let file = pending?.file { NSWorkspace.shared.open(file) }
                pending = nil
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: {
            Text("“\(pending?.file?.lastPathComponent ?? "")” has comments. The app writes the profile anew and they are lost; the zones stay the same.")
        }
        .alert("Couldn't save", isPresented: Binding { error != nil } set: { if !$0 { error = nil } }) {
            Button("OK") { error = nil }
        } message: {
            Text(error ?? "")
        }
        .onDeleteCommand {
            guard let selection else { return }
            change(selection) { layout in
                switch selection {
                case let .edge(e): layout.edges[e] = target == .standard ? .off : nil
                case let .corner(c): layout.corners[c] = target == .standard ? .off : nil
                }
            }
        }
    }

    private var isShared: Bool { if case .shared = part { true } else { false } }

    // MARK: Header

    @ViewBuilder
    private var header: some View {
        if case let .preset(id) = target, let profile {
            PresetHeader(engine: engine, id: id, profile: profile, select: select)
        } else if let profile {
            ProfileHeader(engine: engine, profiles: profiles, profile: profile, save: { save($0) }, select: select)
            if let id = profile.presetID {
                PresetNoticeList(engine: engine, id: id, profile: profile)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Standard").font(.largeTitle.bold())
                    Spacer()
                    Button("Restore Default Layout…") { confirmRestore = true }
                }
                Text("Used in every app. A profile changes single zones on top of it, for one app or for all.")
                    .foregroundStyle(.secondary)
                if engine.isExcludedApp, let app = profiles.frontmostName {
                    Label("tapboard is off in \(app) (Settings → General → Excluded apps).", systemImage: "nosign")
                        .foregroundStyle(.secondary)
                }
            }
            .confirmationDialog("Restore the default layout?", isPresented: $confirmRestore) {
                Button("Restore", role: .destructive) { engine.restoreBaseLayout() }
            } message: {
                Text("Volume on the right edge, brightness on the left, keyboard light at the top, track swipes at the bottom, mute and play/pause in two corners. Profiles stay as they are.")
            }
        }
    }

    // MARK: Pad switcher

    private var padBar: some View {
        HStack(spacing: 12) {
            Picker("Show", selection: $part) {
                ForEach(engine.trackpads.filter { !engine.isDedicated($0) }, id: \.id) { pad in
                    Label(pad.isBuiltIn ? "Trackpad" : "Magic Trackpad", systemImage: "rectangle.and.hand.point.up.left")
                        .tag(Part.shared(pad.isBuiltIn ? nil : pad.id))
                }
                if engine.trackpads.isEmpty {
                    Label("Trackpad", systemImage: "rectangle.and.hand.point.up.left").tag(Part.shared(nil))
                }
                ForEach(engine.trackpads.filter { engine.isDedicated($0) }, id: \.id) { pad in
                    Label("Control Desk", systemImage: "square.grid.3x3").tag(Part.desk(pad.id))
                }
                if !engine.trackpads.contains(where: engine.isDedicated) {
                    Label("Control Desk", systemImage: "square.grid.3x3").tag(Part.desk(nil))
                }
                Label("Letters", systemImage: "scribble").tag(Part.letters)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            roleMenu
            Spacer()
        }
    }

    /// The role of an external trackpad: edges and corners, or a control desk.
    @ViewBuilder
    private var roleMenu: some View {
        let external = engine.trackpads.filter { !$0.isBuiltIn }
        if !external.isEmpty {
            Menu {
                ForEach(external, id: \.id) { pad in
                    Section("Magic Trackpad \(pad.id % 10000)") {
                        Button {
                            engine.settings.dedicatedTrackpads.remove(pad.id)
                            part = .shared(pad.id)
                        } label: {
                            Label("Edges and Corners", systemImage: engine.isDedicated(pad) ? "" : "checkmark")
                        }
                        Button {
                            engine.settings.dedicatedTrackpads.insert(pad.id)
                            part = .desk(pad.id)
                        } label: {
                            Label("Control Desk (no pointer)", systemImage: engine.isDedicated(pad) ? "checkmark" : "")
                        }
                    }
                }
            } label: {
                Label("Roles", systemImage: "slider.horizontal.3")
            }
            .fixedSize()
            .help("Use a Magic Trackpad for edges and corners, or as a control desk that never moves the pointer")
        }
    }

    // MARK: Parts

    private var trackpad: some View {
        VStack(alignment: .leading, spacing: 18) {
            TrackpadView(engine: engine, layout: layout, base: base, mode: .edit, selection: selection,
                         select: { selection = $0 }, deviceID: { if case let .shared(id) = part { id } else { nil } }())
                .frame(maxWidth: 820)
                .padding(.vertical, 4)
            DisclosureGroup(isExpanded: $showsActivity) {
                ActivityList(engine: engine, limit: 30) { selection = $0 }
                    .padding(.top, 6)
            } label: {
                Label("Activity", systemImage: "list.bullet.rectangle").font(.headline)
            }
            .frame(maxWidth: 820)
        }
    }

    private var desk: some View {
        VStack(alignment: .leading, spacing: 12) {
            if case .desk(nil) = part {
                Label("No trackpad is a control desk yet. Connect a Magic Trackpad and choose Roles → Control Desk; until then, these pages are a plan.",
                      systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
            GridPagesEditor(pages: layout.pages, inherits: target != .standard, engine: engine) { pages in
                change(nil) { $0.pages = pages }
            }
        }
    }

    private var letters: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Hold Fn and draw a capital letter with one finger anywhere on the trackpad. Only the letters listed here are recognized. Experimental: the shapes are hand-drawn and not measured yet.")
                .foregroundStyle(.secondary)
            Form {
                Section {
                    if layout.glyphs.isEmpty {
                        Text(base?.glyphs.isEmpty == false ? "None of its own; the letters below come from \(inheritedName)." : "No letters yet.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(layout.glyphs.keys.sorted(), id: \.self) { letter in
                        HStack(spacing: 12) {
                            GlyphShape(letter: letter).frame(width: 34, height: 34)
                            Text(letter).font(.title2.bold().monospaced()).frame(width: 24)
                            Image(systemName: layout.glyphs[letter]?.symbol ?? "questionmark").foregroundStyle(.tint)
                            Text(layout.glyphs[letter]?.displayName ?? "")
                            Spacer()
                            Button("Edit") { openGlyph = GlyphItem(letter: letter, isNew: false) }
                            Button(role: .destructive) { change(nil) { $0.glyphs[letter] = nil } } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                        }
                    }
                    if let base, !base.glyphs.isEmpty {
                        ForEach(base.glyphs.keys.sorted().filter { layout.glyphs[$0] == nil }, id: \.self) { letter in
                            HStack(spacing: 12) {
                                GlyphShape(letter: letter).frame(width: 34, height: 34).opacity(0.5)
                                Text(letter).font(.title2.monospaced()).frame(width: 24).foregroundStyle(.secondary)
                                Text(base.glyphs[letter]?.displayName ?? "").foregroundStyle(.secondary).italic()
                                Text(inheritedName).font(.caption).foregroundStyle(.secondary)
                                    .padding(.horizontal, 5).background(.quaternary, in: .capsule)
                            }
                        }
                    }
                }
                Section {
                    Button("Add Letter…") {
                        let free = Glyphs.templates.keys.sorted().first { layout.glyphs[$0] == nil } ?? "A"
                        openGlyph = GlyphItem(letter: free, isNew: true)
                    }
                } footer: {
                    Text("The drawing shows how each letter is drawn: start at the dot. If “Press 🌐 key to” in System Settings → Keyboard is set to an action, releasing Fn triggers it as well; set it to “Do Nothing”.")
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(maxWidth: 820)
        }
    }

    // MARK: Inspector

    private func inspector(_ zone: ZoneID) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(zone.title).font(.title3.bold())
                    Text(summary(zone)).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button { selection = nil } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
            }
            .padding([.horizontal, .top], 16)
            .padding(.bottom, 4)
            Form {
                switch zone {
                case let .edge(edge):
                    EdgeZoneForm(edge: edge, zone: Binding {
                        target == .standard ? layout.zone(edge) : layout.edges[edge]
                    } set: { new in change(zone) { $0.edges[edge] = new } }, inherits: target != .standard, engine: engine, apps: apps)
                case let .corner(corner):
                    CornerZoneForm(corner: corner, zone: Binding {
                        target == .standard ? layout.zone(corner) : layout.corners[corner]
                    } set: { new in change(zone) { $0.corners[corner] = new } }, inherits: target != .standard, engine: engine, apps: apps)
                        .id(corner)
                }
            }
            .formStyle(.grouped)
        }
    }

    private func summary(_ zone: ZoneID) -> String {
        switch zone {
        case let .edge(e):
            let own = layout.edges[e]
            return (own ?? base?.zone(e) ?? .off).label(on: e).map { own == nil && base != nil ? String(localized: "\($0) (from \(inheritedName))") : $0 } ?? String(localized: "Off")
        case let .corner(c):
            let own = layout.corners[c]
            return (own ?? base?.zone(c) ?? .off).summary.map { own == nil && base != nil ? String(localized: "\($0) (from \(inheritedName))") : $0 } ?? String(localized: "Does nothing yet")
        }
    }

    // MARK: Saving and undo

    /// Changes the layout at once and registers the change for ⌘Z. Changes to the same zone within
    /// a second and a half are one undo step, so typing a URL is not undone letter by letter.
    private func change(_ zone: ZoneID?, _ edit: (inout TapboardCore.Layout) -> Void) {
        let old = layout
        var next = old
        edit(&next)
        guard next != old else { return }
        let now = Date()
        let coalesce = lastUndo.map { $0.zone == zone && zone != nil && now.timeIntervalSince($0.date) < 1.5 } ?? false
        // The first change to a preset makes a new profile, which this page can't undo.
        if case .preset = target {} else if !coalesce { registerUndo(back: old, forward: next) }
        lastUndo = (zone, now)
        setLayout(next)
    }

    private func registerUndo(back: TapboardCore.Layout, forward: TapboardCore.Layout) {
        let page = self
        undoManager?.registerUndo(withTarget: engine) { _ in
            MainActor.assumeIsolated {
                page.setLayout(back)
                page.registerUndo(back: forward, forward: back)
            }
        }
        undoManager?.setActionName("Change Layout")
    }

    private func setLayout(_ next: TapboardCore.Layout) {
        switch target {
        case .standard:
            engine.setBaseLayout(next)
        case .profile:
            guard var updated = profile else { return }
            updated.layout = next
            save(updated)
        case let .preset(id):
            do {
                if let file = try engine.customize(id, to: next) { select(.profile(file)) }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// Saves a profile, asking first if its file has comments that would be lost.
    private func save(_ profile: Profile) {
        if let file = profile.file, !confirmedFiles.contains(file), profiles.hasComments(profile) {
            pending = profile
        } else {
            write(profile)
        }
    }

    private func write(_ profile: Profile) {
        do {
            let file = try profiles.save(profile)
            if case let .profile(current) = target, current != file { select(.profile(file)) }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Name, apps, what it builds on, warnings and file actions of a profile.
struct ProfileHeader: View {
    @Bindable var engine: EdgeEngine
    let profiles: ProfileManager
    let profile: Profile
    let save: (Profile) -> Void
    let select: (LayoutTarget) -> Void
    @State private var name = ""
    @State private var confirmTrash = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                TextField("Name", text: $name)
                    .font(.largeTitle.bold())
                    .textFieldStyle(.plain)
                    .onSubmit(rename)
                    .onAppear { name = profile.name }
                Spacer()
                if profile.name == engine.activeProfile?.name {
                    Text("In use now").font(.caption).padding(.horizontal, 7).padding(.vertical, 2)
                        .background(.green.opacity(0.2), in: .capsule)
                }
                fileMenu
            }
            apps
            HStack {
                Picker("Builds on", selection: Binding { profile.extends } set: { var p = profile; p.extends = $0; save(p) }) {
                    Text("Standard").tag("default")
                    ForEach(profiles.library.profiles.filter { $0.name != profile.name }, id: \.name) { Text($0.name).tag($0.name) }
                    ForEach(profiles.library.presets.keys.sorted(), id: \.self) { id in
                        Text("Preset: \(profiles.library.presets[id]?.name ?? id)").tag(ProfileLibrary.extends(preset: id))
                    }
                    if let id = profile.presetID, profiles.library.presets[id] == nil {
                        Text("Preset “\(id)” (switched off)").tag(profile.extends)
                    }
                }
                .fixedSize()
                Text("Zones this profile doesn't set come from there.").font(.caption).foregroundStyle(.secondary)
            }
            if let id = profile.presetID {
                PresetControls(engine: engine, id: id)
            }
            ForEach(profile.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
        .confirmationDialog("Move “\(profile.name)” to the Trash?", isPresented: $confirmTrash) {
            Button("Move to Trash", role: .destructive) {
                try? profiles.trash(profile)
                select(.standard)
            }
        } message: {
            Text("The file goes to the Trash, where you can still get it back. Scripts next to it stay.")
        }
    }

    private var apps: some View {
        HStack(spacing: 6) {
            Text("For").foregroundStyle(.secondary)
            if profile.match.contains("*") {
                chip(String(localized: "All apps"), id: "*")
            } else {
                ForEach(profile.match, id: \.self) { id in chip(AppPicker.name(of: id), id: id) }
                if profile.match.isEmpty { Text("no app").foregroundStyle(.secondary) }
            }
            Menu {
                Button("Add an App…") {
                    guard let app = AppPicker.choose() else { return }
                    var p = profile
                    p.match = p.match.filter { $0 != "*" } + [app.bundleID]
                    save(p)
                }
                if let id = profiles.frontmostBundleID, !profile.match.contains(id) {
                    Button("Add \(profiles.frontmostName ?? id)") { var p = profile; p.match.append(id); save(p) }
                }
                Button("All Apps") { var p = profile; p.match = ["*"]; save(p) }
            } label: {
                Image(systemName: "plus.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private func chip(_ title: String, id: String) -> some View {
        HStack(spacing: 4) {
            AppIcon(bundleIDs: [id]).frame(width: 16, height: 16)
            Text(title)
            Button {
                var p = profile
                p.match.removeAll { $0 == id }
                save(p)
            } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(.quaternary, in: .capsule)
        .help(id)
    }

    private var fileMenu: some View {
        Menu {
            if let file = profile.file {
                Button("Edit as File") { NSWorkspace.shared.open(file) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
            Button("Duplicate") {
                if let file = try? profiles.duplicate(profile) { select(.profile(file)) }
            }
            Button("Export…") { export() }
            Divider()
            Button("Move to Trash…", role: .destructive) { confirmTrash = true }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func rename() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != profile.name else { name = profile.name; return }
        var p = profile
        p.name = trimmed
        save(p)
    }

    /// The profile's file alone, or a folder with its scripts.
    private func export() {
        let files = profiles.files(of: profile)
        guard let main = files.first else { return }
        let panel = NSSavePanel()
        if files.count == 1 {
            panel.nameFieldStringValue = main.lastPathComponent
            panel.allowedContentTypes = [.yaml]
        } else {
            panel.nameFieldStringValue = profile.name
            panel.message = String(localized: "The profile and its scripts go into a new folder.")
        }
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            if files.count == 1 {
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.copyItem(at: main, to: target)
            } else {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                for file in files {
                    let destination = target.appending(path: file.lastPathComponent)
                    try? FileManager.default.removeItem(at: destination)
                    try FileManager.default.copyItem(at: file, to: destination)
                }
            }
            message = String(localized: "Exported to \(target.lastPathComponent).")
        } catch {
            message = String(localized: "Export failed: \(error.localizedDescription)")
        }
    }
}
