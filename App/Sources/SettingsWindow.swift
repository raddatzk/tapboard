import AppKit
import MultitouchBridge
import Profiles
import SwiftUI
import TapboardCore
import UniformTypeIdentifiers

/// Settings (CONCEPT.md "Settings and zone editor"): general switches, tuning, MIDI and scripts,
/// diagnostics. What the zones do is edited in the app window. Changes apply at once and are saved.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let engine: EdgeEngine
    private let launchAtLogin = LaunchAtLogin()

    init(engine: EdgeEngine, openMainWindow: @escaping () -> Void) {
        self.engine = engine
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 680),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = String(localized: "tapboard Settings")
        window.contentView = NSHostingView(rootView: SettingsView(engine: engine, launchAtLogin: launchAtLogin,
                                                                       openMainWindow: openMainWindow))
        window.center()
        window.setFrameAutosaveName("Settings")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func showWindow(_ sender: Any?) {
        engine.viewers.insert("settings")
        engine.refreshValues()
        launchAtLogin.refresh()
        super.showWindow(sender)
    }

    func windowWillClose(_ notification: Notification) {
        engine.viewers.remove("settings")
    }
}

struct SettingsView: View {
    @Bindable var engine: EdgeEngine
    @Bindable var launchAtLogin: LaunchAtLogin
    let openMainWindow: () -> Void
    @State private var conflicts: [String] = []

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { general }
            Tab("Tuning", systemImage: "slider.horizontal.3") { tuning }
            Tab("MIDI & Scripts", systemImage: "pianokeys") { MIDIScriptsTab(engine: engine) }
            Tab("Diagnostics", systemImage: "stethoscope") { DiagnosticsTab(engine: engine) }
        }
        .frame(minWidth: 560, minHeight: 680)
    }

    // MARK: General

    @Bindable private var updater = Updater.shared

    private var updates: some View {
        Section {
            Toggle("Check for updates every day", isOn: $updater.checksAutomatically)
                .disabled(!updater.isAvailable)
            LabeledContent("tapboard \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")") {
                Button("Check Now") { updater.checkForUpdates() }
                    .disabled(!updater.isAvailable || !updater.canCheck)
            }
        } header: {
            Text("Updates")
        } footer: {
            if !updater.isAvailable {
                Text("This build doesn’t update itself: it is a development build.")
            } else if let last = updater.lastCheck {
                Text("Last checked \(last.formatted(date: .abbreviated, time: .shortened)). Installed with Homebrew? Updates come here too; `brew upgrade` leaves tapboard alone.")
            } else {
                Text("Installed with Homebrew? Updates come here too; `brew upgrade` leaves tapboard alone.")
            }
        }
    }

    private var general: some View {
        Form {
            if !conflicts.isEmpty {
                Section {
                    Label(Conflicts.message(for: conflicts), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Section {
                LabeledContent("Edges, corners and profiles") {
                    Button("Open tapboard…") { openMainWindow() }
                }
                Toggle("Open at login", isOn: $launchAtLogin.isEnabled)
                if launchAtLogin.needsApproval {
                    HStack {
                        Text("Allow tapboard under Login Items to finish.").foregroundStyle(.secondary)
                        Button("Open Login Items…") { launchAtLogin.openLoginItems() }
                    }
                }
                if let error = launchAtLogin.error {
                    Text(error).foregroundStyle(.red)
                }
            }
            updates
            Section("Haptics") {
                Toggle("Haptic feedback", isOn: $engine.settings.hapticsEnabled)
                Picker("Strength", selection: $engine.settings.hapticStrength) {
                    ForEach(HapticStrength.allCases, id: \.self) { Text($0.title) }
                }
                .pickerStyle(.segmented)
                .disabled(!engine.settings.hapticsEnabled)
                LabeledContent("A tick, then an end stop") {
                    Button("Feel It") { engine.testHaptics() }
                }
            }
            Section {
                LabeledContent("Pause and resume") {
                    KeyField(combo: Binding { engine.settings.pauseShortcut.flatMap(KeyCombo.init) } set: {
                        engine.settings.pauseShortcut = $0?.profileText
                    })
                }
                if engine.settings.pauseShortcut != nil {
                    Button("Remove Shortcut") { engine.settings.pauseShortcut = nil }
                }
            } header: {
                Text("Shortcut")
            } footer: {
                Text("Works in every app: pauses tapboard for an hour, or resumes it. Use a combination with ⌘, ⌥ or ⌃ that no app needs. Which trackpad is a control desk is set in the app window, above the trackpad.")
            }
            Section {
                Toggle("Get new presets from GitHub", isOn: $engine.settings.downloadPresets)
            } header: {
                Text("Presets")
            } footer: {
                Text("When tapboard starts it fetches the preset catalog from the tapboard repository on GitHub, so new and fixed presets arrive without an update. Only the catalog is downloaded; nothing about you or your profiles is sent. Off: the presets that came with this version.")
            }
            Section("On screen") {
                Toggle("Show the level while a slider moves", isOn: $engine.settings.showLevelHUD)
                Toggle("Confirm swipes and taps", isOn: $engine.settings.showActionHUD)
                Toggle("Show the layout while touching a dedicated trackpad", isOn: $engine.settings.showGridOverlay)
            }
            ClipboardHistorySection(engine: engine)
            ExcludedAppsSection(engine: engine)
            Section {
                Toggle("Announce levels and actions with VoiceOver", isOn: $engine.settings.announceChanges)
            } header: {
                Text("Accessibility")
            } footer: {
                Text("Wider edges and corners and longer timings for taps and long presses are in Tuning.")
            }
        }
        .formStyle(.grouped)
        .onAppear { conflicts = Conflicts.running() }
    }

    private func roleBinding(_ trackpad: Trackpad) -> Binding<Bool> {
        Binding { engine.isDedicated(trackpad) } set: { dedicated in
            if dedicated { engine.settings.dedicatedTrackpads.insert(trackpad.id) } else { engine.settings.dedicatedTrackpads.remove(trackpad.id) }
        }
    }

    // MARK: Tuning

    private var tuning: some View {
        Form {
            Section {
                tuningSlider(String(localized: "Edge width"), value: $engine.settings.stripMM, range: Settings.ranges.stripMM, step: 1,
                             format: "%.0f mm", help: String(localized: "How far from the edge a touch may start."))
                tuningSlider(String(localized: "Slider travel"), value: $engine.settings.sliderSpanMM, range: Settings.ranges.sliderSpanMM,
                             step: 5, format: "%.0f mm", help: String(localized: "How far to slide from 0 to 100 %. Shorter is faster."))
                tuningSlider(String(localized: "Swipe distance"), value: $engine.settings.swipeDistanceMM,
                             range: Settings.ranges.swipeDistanceMM, step: 1, format: "%.0f mm",
                             help: String(localized: "How far to swipe to skip a track."))
                tuningSlider(String(localized: "Corner size"), value: $engine.settings.cornerMM, range: Settings.ranges.cornerMM, step: 1,
                             format: "%.0f mm", help: String(localized: "How far from the corner a tap may land."))
            } header: {
                Text("Zones")
            }
            Section {
                tuningSlider(String(localized: "Double-tap window"), value: msBinding($engine.settings.doubleTapWindow),
                             range: ms(Settings.ranges.doubleTapWindow),
                             step: 10, format: "%.0f ms", help: String(localized: "Longest pause between the two taps in a corner that also has a single tap. A corner with only a double tap waits up to a second."))
                tuningSlider(String(localized: "Long press"), value: msBinding($engine.settings.longPressDuration),
                             range: ms(Settings.ranges.longPressDuration),
                             step: 50, format: "%.0f ms", help: String(localized: "How long a finger rests in a corner for a long press or a held key."))
                tuningSlider(String(localized: "Typing guard"), value: msBinding($engine.settings.typingGuard),
                             range: ms(Settings.ranges.typingGuard),
                             step: 50, format: "%.0f ms", help: String(localized: "Edges and corners ignore a touch this soon after a key press. 0 switches it off."))
            } header: {
                Text("Timing")
            } footer: {
                Text("The defaults come from measurements on a MacBook trackpad; the typing guard is a guess so far.")
            }
            Section {
                Button("Restore Defaults") {
                    let d = Settings.standard
                    engine.settings.stripMM = d.stripMM
                    engine.settings.sliderSpanMM = d.sliderSpanMM
                    engine.settings.swipeDistanceMM = d.swipeDistanceMM
                    engine.settings.doubleTapWindow = d.doubleTapWindow
                    engine.settings.longPressDuration = d.longPressDuration
                    engine.settings.cornerMM = d.cornerMM
                    engine.settings.typingGuard = d.typingGuard
                }
            }
        }
        .formStyle(.grouped)
    }

    private func tuningSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double,
                              format: String, help: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) { Text(String(format: format, value.wrappedValue)).monospacedDigit() }
            Slider(value: value, in: range, step: step)
            Text(help).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func ms(_ range: ClosedRange<Double>) -> ClosedRange<Double> {
        range.lowerBound * 1000...range.upperBound * 1000
    }

    private func msBinding(_ seconds: Binding<Double>) -> Binding<Double> {
        Binding { seconds.wrappedValue * 1000 } set: { seconds.wrappedValue = ($0 / 1000 * 100).rounded() / 100 }
    }
}

extension TapboardCore.Edge {
    var title: String {
        switch self {
        case .left: String(localized: "Left edge")
        case .right: String(localized: "Right edge")
        case .top: String(localized: "Top edge")
        case .bottom: String(localized: "Bottom edge")
        }
    }
}

extension EdgeHalf {
    func title(on edge: TapboardCore.Edge) -> String {
        switch (edge, self) {
        case (.left, .lower), (.right, .lower): String(localized: "Lower half")
        case (.left, .upper), (.right, .upper): String(localized: "Upper half")
        case (.top, .lower), (.bottom, .lower): String(localized: "Left half")
        case (.top, .upper), (.bottom, .upper): String(localized: "Right half")
        }
    }
}

extension CGRect {
    /// The part of an edge's rectangle (y down) that a half covers.
    func half(_ half: EdgeHalf, of edge: TapboardCore.Edge) -> CGRect {
        let (first, second) = divided(atDistance: (edge == .left || edge == .right ? height : width) / 2,
                                      from: edge == .left || edge == .right ? .maxYEdge : .minXEdge)
        return half == .lower ? first : second
    }
}

extension Corner {
    var title: String {
        switch self {
        case .topLeft: String(localized: "Top left")
        case .topRight: String(localized: "Top right")
        case .bottomLeft: String(localized: "Bottom left")
        case .bottomRight: String(localized: "Bottom right")
        }
    }
}

extension EdgeAssignment {
    var title: String {
        switch self {
        case .off: String(localized: "Off")
        case .volume: String(localized: "Volume")
        case .brightness: String(localized: "Display brightness")
        case .keyboardLight: String(localized: "Keyboard light")
        case .trackSwipe: String(localized: "Previous / next track")
        case .clipboardHistory: String(localized: "Clipboard history")
        case .windowSwitcher: String(localized: "Windows of the app")
        }
    }
}

extension CornerAssignment {
    var title: String {
        switch self {
        case .off: String(localized: "Off")
        case .mute: String(localized: "Mute")
        case .playPause: String(localized: "Play / Pause")
        }
    }
}

extension HapticStrength {
    var title: String {
        switch self {
        case .light: String(localized: "Light")
        case .medium: String(localized: "Medium")
        case .strong: String(localized: "Strong")
        }
    }
}
