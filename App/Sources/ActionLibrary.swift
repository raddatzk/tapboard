import AppKit
import Observation
import Profiles
import SwiftUI
import TapboardCore

/// Keys people use all the time, with names, so a zone says "Undo" instead of "⌘Z".
enum CommonKeys {
    struct Entry: Hashable {
        let name: String
        let key: String
        let symbol: String
        var combo: KeyCombo { KeyCombo(key)! }
    }

    static let all: [Entry] = [
        Entry(name: String(localized: "Undo"), key: "cmd+z", symbol: "arrow.uturn.backward"),
        Entry(name: String(localized: "Redo"), key: "shift+cmd+z", symbol: "arrow.uturn.forward"),
        Entry(name: String(localized: "Copy"), key: "cmd+c", symbol: "doc.on.doc"),
        Entry(name: String(localized: "Paste"), key: "cmd+v", symbol: "doc.on.clipboard"),
        Entry(name: String(localized: "Cut"), key: "cmd+x", symbol: "scissors"),
        Entry(name: String(localized: "Save"), key: "cmd+s", symbol: "square.and.arrow.down"),
        Entry(name: String(localized: "Select All"), key: "cmd+a", symbol: "selection.pin.in.out"),
        Entry(name: String(localized: "Find"), key: "cmd+f", symbol: "magnifyingglass"),
        Entry(name: String(localized: "New Tab"), key: "cmd+t", symbol: "plus.square.on.square"),
        Entry(name: String(localized: "Close Tab or Window"), key: "cmd+w", symbol: "xmark.square"),
        Entry(name: String(localized: "Reopen Closed Tab"), key: "shift+cmd+t", symbol: "arrow.counterclockwise.square"),
        Entry(name: String(localized: "Next Tab"), key: "ctrl+tab", symbol: "arrow.right.square"),
        Entry(name: String(localized: "Previous Tab"), key: "ctrl+shift+tab", symbol: "arrow.left.square"),
        Entry(name: String(localized: "Back"), key: "cmd+[", symbol: "chevron.backward"),
        Entry(name: String(localized: "Forward"), key: "cmd+]", symbol: "chevron.forward"),
        Entry(name: String(localized: "Zoom In"), key: "cmd+=", symbol: "plus.magnifyingglass"),
        Entry(name: String(localized: "Zoom Out"), key: "cmd+-", symbol: "minus.magnifyingglass"),
        Entry(name: String(localized: "Actual Size"), key: "cmd+0", symbol: "1.magnifyingglass"),
        Entry(name: String(localized: "Mission Control"), key: "ctrl+up", symbol: "rectangle.3.group"),
        Entry(name: String(localized: "App Windows"), key: "ctrl+down", symbol: "macwindow.on.rectangle"),
        Entry(name: String(localized: "Space Left"), key: "ctrl+left", symbol: "rectangle.lefthalf.inset.filled.arrow.left"),
        Entry(name: String(localized: "Space Right"), key: "ctrl+right", symbol: "rectangle.righthalf.inset.filled.arrow.right"),
        Entry(name: String(localized: "Spotlight"), key: "cmd+space", symbol: "magnifyingglass.circle"),
        Entry(name: String(localized: "Switch App"), key: "cmd+tab", symbol: "square.stack"),
        Entry(name: String(localized: "Hide App"), key: "cmd+h", symbol: "eye.slash"),
        Entry(name: String(localized: "Quit App"), key: "cmd+q", symbol: "power"),
        Entry(name: String(localized: "Screenshot of an Area"), key: "shift+cmd+4", symbol: "camera.viewfinder"),
        Entry(name: String(localized: "Screenshot Tools"), key: "shift+cmd+5", symbol: "camera"),
        Entry(name: String(localized: "Escape"), key: "escape", symbol: "escape"),
        Entry(name: String(localized: "Return"), key: "return", symbol: "return"),
        Entry(name: String(localized: "Space"), key: "space", symbol: "space"),
        Entry(name: String(localized: "Arrow Left"), key: "left", symbol: "arrow.left"),
        Entry(name: String(localized: "Arrow Right"), key: "right", symbol: "arrow.right"),
        Entry(name: String(localized: "Arrow Up"), key: "up", symbol: "arrow.up"),
        Entry(name: String(localized: "Arrow Down"), key: "down", symbol: "arrow.down"),
        Entry(name: String(localized: "Page Up"), key: "pageup", symbol: "arrow.up.to.line"),
        Entry(name: String(localized: "Page Down"), key: "pagedown", symbol: "arrow.down.to.line"),
    ]

    private static let byCombo: [KeyCombo: Entry] = Dictionary(all.map { ($0.combo, $0) }) { a, _ in a }

    static func entry(for combo: KeyCombo) -> Entry? { byCombo[combo] }
}

/// Ready-made scripts for the library.
enum ScriptTemplates {
    static let all: [(name: String, symbol: String, action: Action)] = [
        (String(localized: "Toggle Dark Mode"), "circle.lefthalf.filled",
         .appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")),
        (String(localized: "Display Sleep"), "moon.zzz", .shell("pmset displaysleepnow")),
        (String(localized: "Start Screen Saver"), "sparkles.tv", .shell("open -a ScreenSaverEngine")),
        (String(localized: "Show Desktop"), "menubar.dock.rectangle", .key(KeyCombo("f11")!)),
        (String(localized: "Empty the Trash"), "trash", .appleScript("tell application \"Finder\" to empty trash")),
        (String(localized: "Home Assistant: toggle a light"), "lightbulb", .script("""
            // Set your Home Assistant address, a long-lived token and the light.
            const url = "http://homeassistant.local:8123/api/services/light/toggle"
            tapboard.run({ shell: `curl -s -X POST -H "Authorization: Bearer TOKEN" -d '{"entity_id":"light.desk"}' ${url}` })
            tapboard.hud("Desk light")
            """)),
        (String(localized: "Show a message"), "text.bubble", .script("tapboard.hud(\"Hello from tapboard\")")),
    ]
}

/// Actions that suit an app, offered first when editing its profile.
enum AppSuggestions {
    /// From the preset catalog (presets/_app-shortcuts/), for every app the profile is for.
    @MainActor
    static func actions(for bundleIDs: [String]) -> [(name: String, action: Action)] {
        let lists = PresetCatalog.current?.appShortcuts ?? []
        var seen = Set<KeyCombo>()
        return bundleIDs.flatMap { id in lists.filter { $0.applies(to: id) } }
            .flatMap(\.shortcuts)
            .filter { seen.insert($0.key).inserted }
            .map { ($0.name(in: Locale.preferredLanguages), .key($0.key)) }
    }

    /// A key's name in the apps' shortcut lists ("Blade"), if it has one.
    @MainActor
    static func name(of action: Action, apps: [String]) -> String? {
        guard case let .key(combo) = action else { return nil }
        return (PresetCatalog.current?.appShortcuts ?? []).lazy
            .filter { list in apps.contains(where: list.applies(to:)) }
            .compactMap { $0.shortcuts.first { $0.key == combo }?.name(in: Locale.preferredLanguages) }.first
    }
}

/// The last actions chosen in the library, kept in the user defaults as profile YAML.
@MainActor
@Observable
final class RecentActions {
    static let shared = RecentActions()
    private(set) var actions: [Action] = []
    private let key = "recentActions"

    private init() {
        actions = (UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(Action.init(yaml:))
    }

    func use(_ action: Action) {
        actions.removeAll { $0 == action }
        actions.insert(action, at: 0)
        actions = Array(actions.prefix(8))
        UserDefaults.standard.set(actions.map(\.yaml), forKey: key)
    }
}

/// Installed apps, for "Open an app".
enum InstalledApps {
    struct App: Hashable {
        let name: String
        let url: URL
    }

    @MainActor static let all: [App] = {
        let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                       NSHomeDirectory() + "/Applications"]
        let apps = folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
                .filter { $0.hasSuffix(".app") }
                .map { App(name: String($0.dropLast(4)), url: URL(fileURLWithPath: folder).appending(path: $0)) }
        }
        return Array(Set(apps)).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }()
}

/// The action library (docs/UX.md "Action library"): search and browse every kind of action, the
/// recent ones and suggestions for the profile's app first.
struct ActionLibraryView: View {
    /// Bundle identifiers of the profile being edited, for suggestions.
    let apps: [String]
    let choose: (Action) -> Void
    @State private var search = ""
    @State private var shortcuts: [String] = []
    @State private var category: Category = .all
    private let recents = RecentActions.shared

    enum Category: String, CaseIterable, Identifiable {
        case all = "All", system = "System", keys = "Keys", apps = "Apps", shortcuts = "Shortcuts", scripts = "Scripts"
        var id: Self { self }
        var title: String {
            switch self {
            case .all: String(localized: "All")
            case .system: String(localized: "System")
            case .keys: String(localized: "Keys")
            case .apps: String(localized: "Apps")
            case .shortcuts: String(localized: "Shortcuts")
            case .scripts: String(localized: "Scripts")
            }
        }
    }

    struct Item: Identifiable {
        let id = UUID()
        let name: String
        var detail: String?
        let symbol: String
        var icon: NSImage?
        let action: Action
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Search actions", text: $search)
                    .textFieldStyle(.roundedBorder)
                Picker("Category", selection: $category) {
                    ForEach(Category.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            .padding(12)
            Divider()
            List {
                section(String(localized: "Suggested for this app"), suggested, in: [.all, .keys])
                section(String(localized: "Recent"), recents.actions.map(item(for:)), in: [.all])
                section(String(localized: "System"), Action.Builtin.allCases.map { item(for: .builtin($0)) }, in: [.all, .system])
                section(String(localized: "Keys"), keyItems, in: [.all, .keys])
                section(String(localized: "Shortcuts"), shortcuts.map { Item(name: $0, symbol: "square.2.layers.3d", action: .shortcut($0)) }, in: [.all, .shortcuts])
                section(String(localized: "Scripts"), scriptItems, in: [.all, .scripts])
                section(String(localized: "Apps"), appItems, in: [.all, .apps])
            }
            .listStyle(.inset)
        }
        .frame(width: 380, height: 480)
        .task { shortcuts = await ShortcutList.names() }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [Item], in categories: Set<Category>) -> some View {
        let shown = filtered(items)
        if categories.contains(category), !shown.isEmpty {
            Section(title) {
                ForEach(shown) { item in
                    Button {
                        choose(item.action)
                    } label: {
                        HStack(spacing: 10) {
                            Group {
                                if let icon = item.icon { Image(nsImage: icon).resizable() } else { Image(systemName: item.symbol) }
                            }
                            .frame(width: 20, height: 20)
                            .foregroundStyle(.tint)
                            Text(item.name)
                            Spacer()
                            if let detail = item.detail { Text(detail).foregroundStyle(.secondary).font(.callout) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func filtered(_ items: [Item]) -> [Item] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return Array(items.prefix(category == .all ? 12 : 400)) }
        return items.filter { $0.name.localizedCaseInsensitiveContains(query) || ($0.detail?.localizedCaseInsensitiveContains(query) ?? false) }
    }

    private func item(for action: Action) -> Item {
        let detail: String? = if case let .key(combo) = action.unnamed, action.name != nil || CommonKeys.entry(for: combo) != nil { combo.description } else { nil }
        return Item(name: action.displayName, detail: detail, symbol: action.symbol, action: action)
    }

    private var suggested: [Item] {
        AppSuggestions.actions(for: apps).map { name, action in
            Item(name: name, detail: action.title, symbol: action.symbol, action: action)
        }
    }

    private var keyItems: [Item] {
        [Item(name: "Record a Key…", symbol: "record.circle", action: .key(KeyCombo("space")!))]
            + CommonKeys.all.map { Item(name: $0.name, detail: $0.combo.description, symbol: $0.symbol, action: .key($0.combo)) }
    }

    private var scriptItems: [Item] {
        [Item(name: String(localized: "Open a URL…"), symbol: "link", action: .url("https://")),
         Item(name: String(localized: "Shell Command…"), symbol: "terminal", action: .shell("")),
         Item(name: String(localized: "AppleScript…"), symbol: "applescript", action: .appleScript("")),
         Item(name: String(localized: "JavaScript…"), symbol: "curlybraces", action: .script("tapboard.hud(\"Hello\")"))]
            + ScriptTemplates.all.map { Item(name: $0.name, symbol: $0.symbol, action: $0.action.named($0.name)) }
    }

    private var appItems: [Item] {
        InstalledApps.all.map { app in
            Item(name: String(localized: "Open \(app.name)"), symbol: "app", icon: NSWorkspace.shared.icon(forFile: app.url.path),
                 action: .url(app.url.absoluteString))
        }
    }
}
