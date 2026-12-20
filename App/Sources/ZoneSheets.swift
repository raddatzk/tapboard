import SwiftUI
import TapboardCore

extension EnvironmentValues {
    /// What a profile's unset zones come from, for "Use …": "Standard", a preset or a profile.
    @Entry var inheritedFrom = "Standard"
}

/// What one edge does: the kind of control and its settings, in the inspector. Every change
/// applies at once. In a profile, "Use Standard" leaves the edge to the standard layout.
struct EdgeZoneForm: View {
    let edge: TapboardCore.Edge
    /// nil: the zone is not set in this profile.
    @Binding var zone: EdgeZone?
    /// Whether "Use Standard" is offered (profiles).
    let inherits: Bool
    let engine: EdgeEngine
    var apps: [String] = []
    @Environment(\.inheritedFrom) private var inheritedFrom

    enum Kind: String, CaseIterable, Identifiable {
        case inherit, off, level, stepper, swipe, midi, history
        var id: Self { self }
        var title: String {
            switch self {
            case .inherit: String(localized: "Use Standard")
            case .off: String(localized: "Off")
            case .level: String(localized: "Slider: system level")
            case .stepper: String(localized: "Steps: an action per detent")
            case .swipe: String(localized: "Swipe: an action per swipe")
            case .midi: String(localized: "MIDI controller")
            case .history: String(localized: "Scrub through history")
            }
        }
    }

    /// What the form edits: the whole edge, or the chosen half of a split one.
    private var part: EdgeZone? {
        get { isSplit ? zone?[engine.editedHalf] : zone }
        nonmutating set {
            if isSplit, let newValue { zone?[engine.editedHalf] = newValue } else { zone = newValue }
        }
    }

    private var isSplit: Bool { zone?.isSplit == true }

    /// Splitting keeps the control on the lower (left) half; joining keeps the chosen half, or the
    /// other one if that does nothing.
    private var splitBinding: Binding<Bool> {
        Binding { isSplit } set: { split in
            guard let current = zone, split != current.isSplit else { return }
            if split {
                zone = .split(lower: current, upper: .off)
                engine.editedHalf = .lower
            } else {
                let chosen = current[engine.editedHalf]
                zone = chosen.isOff ? current.parts.first { !$0.isOff } ?? .off : chosen
            }
        }
    }

    private var kind: Kind {
        switch part {
        case nil: .inherit
        case .off, .split: .off
        case .level: .level
        case .stepper: .stepper
        case .swipe: .swipe
        case .midi: .midi
        case .history: .history
        }
    }

    private var kindBinding: Binding<Kind> {
        Binding { kind } set: { new in
            guard new != kind else { return }
            part = switch new {
            case .inherit: nil
            case .off: .off
            case .level: .level(.volume)
            case .stepper: .stepper(forward: .key(KeyCombo("cmd+shift+z")!), backward: .key(KeyCombo("cmd+z")!), detentMM: 4)
            case .swipe: .swipe(forward: .builtin(.nextTrack), backward: .builtin(.previousTrack), distanceMM: nil)
            case .midi: .midi(controller: 20, channel: 1)
            case .history: .history(.clipboard)
            }
        }
    }

    /// Forward is up on the side edges and right on the top and bottom edges.
    private var directions: (forward: String, backward: String) {
        edge == .left || edge == .right ? (String(localized: "Slide up"), String(localized: "Slide down")) : (String(localized: "Slide right"), String(localized: "Slide left"))
    }

    var body: some View {
        if let zone, isSplit || !zone.isOff {
            Section {
                Toggle("Split into two halves", isOn: splitBinding)
                if isSplit {
                    Picker("Half", selection: Binding { engine.editedHalf } set: { engine.editedHalf = $0 }) {
                        // As they lie on the pad: the upper half above, the left one first.
                        ForEach(edge == .left || edge == .right ? [EdgeHalf.upper, .lower] : [.lower, .upper], id: \.self) {
                            Text($0.title(on: edge)).tag($0)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            } footer: {
                if isSplit { Text("A slide belongs to the half it starts in and may run past the middle. A half that is off is normal trackpad.") }
            }
        }
        Section {
            Picker("Control", selection: kindBinding) {
                ForEach(Kind.allCases.filter { inherits && !isSplit || $0 != .inherit }) { kind in
                    Text(kind == .inherit ? String(localized: "Use \(inheritedFrom)") : kind.title).tag(kind)
                }
            }
        }
        details
    }

    @ViewBuilder
    private var details: some View {
        switch part {
        case let .level(level):
            Section {
                Picker("Level", selection: Binding { level } set: { part = .level($0) }) {
                    ForEach(Level.allCases, id: \.self) { Text($0.spokenName) }
                }
            } footer: {
                Text("Starts from the current level, 16 steps with a tick each. Brightness follows the display under the pointer, external ones through DDC.")
            }
        case let .stepper(forward, backward, detent):
            Section {
                labeled(directions.forward) {
                    ActionEditor(action: Binding { forward } set: { part = .stepper(forward: $0 ?? forward, backward: backward, detentMM: detent) },
                                 allowsNone: false, tryIt: engine.tryAction, apps: apps)
                }
                labeled(directions.backward) {
                    ActionEditor(action: Binding { backward } set: { part = .stepper(forward: forward, backward: $0 ?? backward, detentMM: detent) },
                                 allowsNone: false, tryIt: engine.tryAction, apps: apps)
                }
                LabeledContent("Detent") {
                    HStack {
                        Slider(value: Binding { detent } set: { part = .stepper(forward: forward, backward: backward, detentMM: ($0 * 2).rounded() / 2) },
                               in: 1...15)
                        Text(String(format: "%.1f mm", detent)).monospacedDigit().frame(width: 60, alignment: .trailing)
                    }
                }
                presets
            } footer: {
                Text("A jog wheel: one action for every detent along the edge, as long as the finger keeps moving.")
            }
        case let .swipe(forward, backward, distance):
            Section {
                labeled(directions.forward) {
                    ActionEditor(action: Binding { forward } set: { part = .swipe(forward: $0 ?? forward, backward: backward, distanceMM: distance) },
                                 allowsNone: false, tryIt: engine.tryAction, apps: apps)
                }
                labeled(directions.backward) {
                    ActionEditor(action: Binding { backward } set: { part = .swipe(forward: forward, backward: $0 ?? backward, distanceMM: distance) },
                                 allowsNone: false, tryIt: engine.tryAction, apps: apps)
                }
                Toggle("Own swipe distance", isOn: Binding { distance != nil } set: {
                    part = .swipe(forward: forward, backward: backward, distanceMM: $0 ? engine.settings.swipeDistanceMM : nil)
                })
                if let distance {
                    LabeledContent("Distance") {
                        HStack {
                            Slider(value: Binding { distance } set: { part = .swipe(forward: forward, backward: backward, distanceMM: $0.rounded()) },
                                   in: Settings.ranges.swipeDistanceMM)
                            Text(String(format: "%.0f mm", distance)).monospacedDigit().frame(width: 50, alignment: .trailing)
                        }
                    }
                }
            } footer: {
                Text("One action per swipe. Without its own distance it uses the one in Settings → Tuning.")
            }
        case let .midi(controller, channel):
            Section {
                Stepper("Controller (CC): \(controller)", value: Binding { controller } set: { part = .midi(controller: $0, channel: channel) }, in: 0...127)
                Stepper("Channel: \(channel)", value: Binding { channel } set: { part = .midi(controller: controller, channel: $0) }, in: 1...16)
                Button("Send Test Sweep") { engine.sendTestMIDI(controller: controller, channel: channel) }
            } footer: {
                Text("Sends 0–127 across the slider travel from the virtual MIDI source “tapboard”. For MIDI learn, start learning in the app, then click Send Test Sweep or touch the edge.")
            }
        case let .history(source):
            Section {
                Picker("Scrub through", selection: Binding { source } set: { part = .history($0) }) {
                    Text("Clipboard history").tag(HistorySource.clipboard)
                    Text("Windows of the frontmost app").tag(HistorySource.windows)
                }
                .pickerStyle(.radioGroup)
            } footer: {
                Text("Slide to choose, lift to paste or to raise the window. The clipboard history stays in memory and skips passwords; its length and Clear History are in Settings → General.")
            }
        case .off, .split:
            Section {
                (isSplit ? Text("This half does nothing; touches there are normal trackpad use.")
                    : Text("The edge does nothing; touches there are normal trackpad use.")).foregroundStyle(.secondary)
            }
        case nil:
            Section { Text("This profile leaves the edge to the standard layout.").foregroundStyle(.secondary) }
        }
    }

    private var presets: some View {
        Menu("Presets") {
            Button("Undo / Redo") { setSteps("cmd+shift+z", "cmd+z", 6) }
            Button("Zoom in / out") { setSteps("cmd+=", "cmd+-", 6) }
            Button("Arrow keys right / left") { setSteps("right", "left", 2) }
            Button("Arrow keys up / down") { setSteps("up", "down", 3) }
            Button("Volume up / down") { part = .stepper(forward: .builtin(.volumeUp), backward: .builtin(.volumeDown), detentMM: 4) }
        }
        .fixedSize()
    }

    private func setSteps(_ forward: String, _ backward: String, _ detent: Double) {
        part = .stepper(forward: .key(KeyCombo(forward)!), backward: .key(KeyCombo(backward)!), detentMM: detent)
    }
}

/// What one corner does, in the inspector: tap, double tap, long press, a held key, and rhythms.
struct CornerZoneForm: View {
    let corner: Corner
    @Binding var zone: CornerZone?
    let inherits: Bool
    let engine: EdgeEngine
    var apps: [String] = []
    @State private var newPattern = ""
    @Environment(\.inheritedFrom) private var inheritedFrom

    private var z: CornerZone { zone ?? .off }

    private func binding(_ keyPath: WritableKeyPath<CornerZone, Action?>) -> Binding<Action?> {
        Binding { z[keyPath: keyPath] } set: { var copy = z; copy[keyPath: keyPath] = $0; zone = copy }
    }

    var body: some View {
        if inherits {
            Section {
                Toggle("Use \(inheritedFrom)", isOn: Binding { zone == nil } set: { zone = $0 ? nil : CornerZone() })
            } footer: {
                Text("On: this profile leaves the corner to \(inheritedFrom == "Standard" ? String(localized: "the standard layout") : inheritedFrom).")
            }
        }
        if zone != nil || !inherits {
            gestures
            rhythms
        }
    }

    private var hasRhythms: Bool { !z.patterns.isEmpty }

    private var gestures: some View {
        Section {
            labeled(hasRhythms ? String(localized: "Tap (.)") : String(localized: "Tap")) { ActionEditor(action: binding(\.tap), tryIt: engine.tryAction, apps: apps) }
            labeled(hasRhythms ? String(localized: "Double tap (..)") : String(localized: "Double tap")) { ActionEditor(action: binding(\.double), tryIt: engine.tryAction, apps: apps) }
            labeled(hasRhythms ? String(localized: "Long press (-)") : String(localized: "Long press")) { ActionEditor(action: binding(\.long), tryIt: engine.tryAction, apps: apps) }
            labeled(String(localized: "Hold a key")) {
                HStack {
                    Toggle("", isOn: Binding { z.hold != nil } set: { var copy = z; copy.hold = $0 ? KeyCombo("space") : nil; zone = copy })
                        .labelsHidden()
                    if z.hold != nil {
                        KeyField(combo: Binding { z.hold } set: { var copy = z; copy.hold = $0; zone = copy })
                    }
                }
            }
            .disabled(hasRhythms)
        } header: {
            Text("Gestures")
        } footer: {
            Text(hasRhythms
                 ? "With rhythms, a tap is “.”, a double tap “..” and a long press “-”; holding a key is not available."
                 : "A single tap only fires once the double-tap window has passed, if the corner also has a double tap. “Hold a key” keeps the key down while the finger rests (push-to-talk).")
        }
    }

    private var rhythms: some View {
        Section {
            ForEach(z.patterns.keys.sorted(), id: \.self) { pattern in
                labeled(pattern.map { $0 == "." ? "●" : "▬" }.joined(separator: " ")) {
                    HStack(alignment: .top) {
                        ActionEditor(action: Binding { z.patterns[pattern] } set: { action in
                            var copy = z
                            copy.patterns[pattern] = action
                            zone = copy
                        }, allowsNone: false, tryIt: engine.tryAction, apps: apps)
                        Button(role: .destructive) {
                            var copy = z
                            copy.patterns[pattern] = nil
                            zone = copy
                        } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                    }
                }
            }
            HStack {
                TextField("New rhythm", text: $newPattern, prompt: Text("New rhythm, e.g. ..-"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .onSubmit(addPattern)
                Button("Add", action: addPattern)
                    .disabled(!CornerZone.isPattern(newPattern) || z.patterns[newPattern] != nil)
            }
        } header: {
            Text("Rhythms")
        } footer: {
            Text("“.” is a short tap (up to 350 ms), “-” a long one (up to 800 ms); a pause of 400 ms ends the rhythm. Up to 8 taps.")
        }
    }

    private func addPattern() {
        guard CornerZone.isPattern(newPattern), z.patterns[newPattern] == nil else { return }
        var copy = z
        copy.patterns[newPattern] = .builtin(.playPause)
        if copy.patterns.count == 1 { copy.hold = nil }
        zone = copy
        newPattern = ""
    }
}

/// A letter drawn with Fn held and its action.
struct GlyphSheet: View {
    @State var letter: String
    @State var action: Action?
    let taken: Set<String>
    let isNew: Bool
    let engine: EdgeEngine
    let done: (String, Action?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Picker("Letter", selection: $letter) {
                    ForEach(Glyphs.templates.keys.sorted(), id: \.self) { l in
                        Text(l).tag(l).disabled(taken.contains(l) && l != letter)
                    }
                }
                .disabled(!isNew)
                labeled(String(localized: "Action")) { ActionEditor(action: $action, allowsNone: false, tryIt: engine.tryAction) }
            }
            .formStyle(.grouped)
            SheetButtons(title: String(localized: "Letter \(letter)")) { done(letter, action); dismiss() } cancel: { dismiss() }
        }
        .frame(width: 520)
        .frame(minHeight: 260)
    }
}

/// Title on the left, Cancel and Done on the right, at the bottom of a sheet.
struct SheetButtons: View {
    let title: String
    let done: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            Button("Cancel", role: .cancel, action: cancel).keyboardShortcut(.cancelAction)
            Button("Done", action: done).keyboardShortcut(.defaultAction)
        }
        .padding(16)
    }
}

/// A form row with the label on top of a wide control.
func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        Text(title).font(.subheadline.weight(.medium))
        content()
    }
}

extension EdgeEngine {
    /// Runs an action from a dialog's Try button.
    func tryAction(_ action: Action) {
        runner.run(action)
        refreshValues()
    }
}
