import AppKit
import SwiftUI
import TapboardCore
import UniformTypeIdentifiers

/// One action of any kind (CONCEPT.md "Concepts": Action). The button shows what it does and opens
/// the action library; below it, the fields of the chosen kind (a key to record, a URL, a script).
/// A system action has no fields: the library is where it is chosen.
/// Used for corners, edges, letters and grid buttons.
struct ActionEditor: View {
    @Binding var action: Action?
    /// Whether the action can be removed.
    var allowsNone = true
    /// Runs the action once, to try it.
    var tryIt: ((Action) -> Void)?
    /// The apps of the profile being edited, for suggestions in the library.
    var apps: [String] = []
    @State private var showsLibrary = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    showsLibrary = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: action?.symbol ?? "plus.circle")
                            .foregroundStyle(action == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                            .frame(width: 18)
                        Text(action?.displayName ?? String(localized: "Choose an Action…"))
                            .foregroundStyle(action == nil ? .secondary : .primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showsLibrary, arrowEdge: .trailing) {
                    ActionLibraryView(apps: apps) { chosen in
                        action = chosen
                        RecentActions.shared.use(chosen)
                        showsLibrary = false
                    }
                }
                if let tryIt, let action {
                    Button { tryIt(action) } label: { Image(systemName: "play.fill") }
                        .help("Try: runs the action once")
                }
                if allowsNone, action != nil {
                    Button { action = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .help("Remove the action")
                }
            }
            nameField
            detail
        }
    }

    /// A name of the person's own, for the HUD, the layout and the activity list: "Shell command"
    /// doesn't say which one ran. System actions have names that fit.
    @ViewBuilder
    private var nameField: some View {
        if let base = action?.unnamed, !base.isBuiltin {
            field(String(localized: "Name")) {
                TextField("Name", text: Binding { action?.name ?? "" } set: { action = action?.named($0) },
                          prompt: Text(verbatim: base.displayName))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .help("Shown when the action runs and in the layout. Leave it empty for the standard name.")
            }
        }
    }

    /// Changes what the action does and keeps its name.
    private func change(to new: Action) {
        action = new.named(action?.name)
    }

    @ViewBuilder
    private var detail: some View {
        switch action?.unnamed {
        case .builtin, .named, nil:
            EmptyView()
        case let .key(combo):
            field(String(localized: "Key")) { KeyField(combo: Binding { combo } set: { if let combo = $0 { change(to: .key(combo)) } }) }
        case let .shortcut(name):
            field(String(localized: "Shortcut")) { ShortcutField(name: Binding { name } set: { change(to: .shortcut($0)) }) }
        case let .url(text):
            field(String(localized: "Opens")) {
                TextField("https://…, or an app", text: Binding { text } set: { change(to: .url($0)) })
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                Button("App…") {
                    let panel = NSOpenPanel()
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    panel.allowedContentTypes = [.application]
                    if panel.runModal() == .OK, let url = panel.url { change(to: .url(url.absoluteString)) }
                }
            }
        case .shell, .appleScript, .script:
            sourceEditor
        }
    }

    /// The editable part of the chosen action, under it and labelled, so it doesn't read as a
    /// second choice: the button above picks the kind, this changes what it does.
    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
            content()
        }
        .padding(.leading, 4)
    }

    private var sourceEditor: some View {
        let source = Binding<String> {
            switch action?.unnamed {
            case let .shell(s), let .appleScript(s), let .script(s): s
            default: ""
            }
        } set: { text in
            switch action?.unnamed {
            case .shell: change(to: .shell(text))
            case .appleScript: change(to: .appleScript(text))
            case .script: change(to: .script(text))
            default: break
            }
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text(sourceTitle).font(.caption).foregroundStyle(.secondary)
            TextEditor(text: source)
                .font(.system(.callout, design: .monospaced))
                .frame(minHeight: 60, maxHeight: 150)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(.separator))
            Text(sourceHelp).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var sourceTitle: String {
        switch action?.unnamed {
        case .shell: String(localized: "Command")
        case .appleScript: String(localized: "AppleScript")
        default: String(localized: "JavaScript")
        }
    }

    private var sourceHelp: String {
        switch action?.unnamed {
        case .shell: String(localized: "Runs with /bin/zsh -c, without a terminal.")
        case .appleScript: String(localized: "Runs with osascript; apps may ask for permission the first time.")
        default: String(localized: "tapboard.run, key, hud, haptic, log, level, setLevel, midi, app, profile, zone, state. A run stops after 0.5 s; log() and errors appear in Settings → MIDI & Scripts.")
        }
    }
}

/// A key with modifiers: click and press the keys, or type `cmd+shift+4`.
struct KeyField: View {
    @Binding var combo: KeyCombo?
    @State private var recording = false
    @State private var text = ""
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                recording ? stop() : start()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: recording ? "record.circle.fill" : "record.circle")
                        .foregroundStyle(recording ? .red : .secondary)
                    Text(recording ? String(localized: "Press keys…") : combo?.description ?? String(localized: "Record"))
                        .frame(minWidth: 70)
                }
            }
            .help("Click, then press the key combination")
            TextField("or type cmd+shift+4", text: $text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 150)
                .onSubmit { if let parsed = KeyCombo(text) { combo = parsed } }
                .onAppear { text = combo?.profileText ?? "" }
                .onChange(of: combo) { text = combo?.profileText ?? "" }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            var modifiers: Set<KeyCombo.Modifier> = []
            let flags = event.modifierFlags
            if flags.contains(.command) { modifiers.insert(.command) }
            if flags.contains(.shift) { modifiers.insert(.shift) }
            if flags.contains(.option) { modifiers.insert(.option) }
            if flags.contains(.control) { modifiers.insert(.control) }
            // Arrow and function keys carry .function on their own; only keep it for other keys.
            if flags.contains(.function), event.specialKey == nil { modifiers.insert(.function) }
            // By the character the key types on this layout (`z` on a German Z key), so the runner
            // finds the same key again; keys whose character tapboard can't name keep their position.
            let typed = event.characters(byApplyingModifiers: [])?.lowercased() ?? ""
            let names: [(KeyCombo.Modifier, String)] = [(.control, "ctrl"), (.option, "opt"), (.shift, "shift"), (.command, "cmd"), (.function, "fn")]
            let text = (names.filter { modifiers.contains($0.0) }.map(\.1) + [typed]).joined(separator: "+")
            if typed.count == 1, typed != "+", let byCharacter = KeyCombo(text) {
                combo = byCharacter
            } else if let recorded = KeyCombo(keyCode: event.keyCode, modifiers: modifiers) {
                combo = recorded
            }
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// A shortcut of the Shortcuts app by name, with the names from `shortcuts list` to choose from.
struct ShortcutField: View {
    @Binding var name: String
    @State private var names: [String] = []

    var body: some View {
        HStack(spacing: 6) {
            TextField("Shortcut name", text: $name)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
            Menu {
                if names.isEmpty { Text("No shortcuts found") }
                ForEach(names, id: \.self) { item in Button(item) { name = item } }
            } label: {
                Image(systemName: "list.bullet")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .loadsShortcuts(into: $names)
    }
}

/// The names of the person's shortcuts. Reading them takes a moment, so a view shows the last list
/// at once and reads again each time it appears or tapboard comes to the front: a shortcut just
/// made in the Shortcuts app is there on the way back.
enum ShortcutList {
    @MainActor fileprivate static var last: [String] = []

    @MainActor
    static func names() async -> [String] {
        let list = await Task.detached { () -> [String]? in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["list"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init).sorted()
        }.value
        if let list { last = list }
        return last
    }
}

extension View {
    /// Keeps `names` at the person's current shortcuts while the view is shown.
    func loadsShortcuts(into names: Binding<[String]>) -> some View {
        task {
            names.wrappedValue = ShortcutList.last
            names.wrappedValue = await ShortcutList.names()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { names.wrappedValue = await ShortcutList.names() }
        }
    }
}
