import AppKit
import SwiftUI
import TapboardCore

/// Apps in which edges, corners and letters do nothing (games, remote desktops, virtual machines).
struct ExcludedAppsSection: View {
    @Bindable var engine: EdgeEngine

    var body: some View {
        Section {
            ForEach(engine.settings.excludedApps, id: \.self) { id in
                HStack {
                    AppIcon(bundleIDs: [id]).frame(width: 18, height: 18)
                    Text(AppPicker.name(of: id))
                    Spacer()
                    Button(role: .destructive) {
                        engine.settings.excludedApps.removeAll { $0 == id }
                    } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                }
            }
            Button("Add App…") {
                guard let app = AppPicker.choose(), !engine.settings.excludedApps.contains(app.bundleID) else { return }
                engine.settings.excludedApps.append(app.bundleID)
            }
        } header: {
            Text("Excluded apps")
        } footer: {
            Text("While one of these apps is in front, edges, corners and letters do nothing and the trackpad works as usual. A dedicated trackpad keeps working.")
        }
    }
}

/// How long the clipboard history is, and a way to forget it.
struct ClipboardHistorySection: View {
    @Bindable var engine: EdgeEngine

    var body: some View {
        Section {
            Stepper("Keep the last \(engine.settings.clipboardHistoryLength) texts",
                    value: $engine.settings.clipboardHistoryLength,
                    in: Settings.ranges.clipboardHistoryLength, step: 5)
            LabeledContent(status) {
                Button("Clear History") { engine.clearClipboardHistory() }
                    .disabled(engine.clipboardItemCount == 0)
            }
        } header: {
            Text("Clipboard history")
        } footer: {
            Text("Only for an edge set to scrub through the clipboard. The history stays in memory: quitting tapboard forgets it, and items that password managers mark as secret are never kept.")
        }
    }

    private var status: String {
        guard engine.isClipboardWatched else { return String(localized: "Not in use: no edge scrubs through the clipboard") }
        let count = engine.clipboardItemCount
        return count == 1 ? String(localized: "1 text in memory") : String(localized: "\(count) texts in memory")
    }
}

/// The virtual MIDI source, a test sweep for MIDI learn, and what scripts logged.
struct MIDIScriptsTab: View {
    @Bindable var engine: EdgeEngine
    @State private var controller = 20
    @State private var channel = 1

    var body: some View {
        Form {
            Section {
                LabeledContent("Virtual source", value: "tapboard")
                Stepper("Controller (CC): \(controller)", value: $controller, in: 0...127)
                Stepper("Channel: \(channel)", value: $channel, in: 1...16)
                Button("Send Test Sweep") { engine.sendTestMIDI(controller: controller, channel: channel) }
            } header: {
                Text("MIDI")
            } footer: {
                Text("Music apps list “tapboard” as a MIDI input. Edges, faders and XY pads send control changes as soon as a finger touches them, so MIDI learn works: start learning in the app, then touch the zone or send a test sweep here.")
            }
            Section {
                if engine.scriptLog.isEmpty {
                    Text("Nothing logged yet. Scripts write here with tapboard.log(); errors and runs stopped after 0.5 s show up too.")
                        .foregroundStyle(.secondary)
                }
                ForEach(engine.scriptLog.suffix(100).reversed()) { entry in
                    HStack(alignment: .firstTextBaseline) {
                        Text(entry.date.formatted(date: .omitted, time: .standard))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text(entry.message)
                            .font(.system(.callout, design: .monospaced))
                            .foregroundStyle(entry.isError ? .red : .primary)
                            .textSelection(.enabled)
                    }
                }
            } header: {
                HStack {
                    Text("Script log")
                    Spacer()
                    Button("Clear") { engine.clearScriptLog() }.disabled(engine.scriptLog.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// What tapboard sees and can reach: other trackpad tools, the live touch view, every control.
struct DiagnosticsTab: View {
    @Bindable var engine: EdgeEngine
    @State private var conflicts: [String] = []
    @State private var controls: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !conflicts.isEmpty {
                    Label(Conflicts.message(for: conflicts), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                GroupBox("Activity") {
                    ActivityList(engine: engine, limit: 100).padding(4)
                }
                TouchViewerView(engine: engine)
                GroupBox("Controls") {
                    VStack(alignment: .leading, spacing: 8) {
                        if let controls {
                            Text(controls).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        HStack {
                            Button("Read Every Control") { controls = engine.selfTestControls() }
                            if let controls {
                                Button("Copy") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(controls, forType: .string)
                                }
                            }
                        }
                        Text("Volume, brightness (built-in and DDC), keyboard light, the time since the last key press and the script time limit. Useful in a bug report.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(4)
                }
            }
            .padding(20)
        }
        .onAppear { conflicts = Conflicts.running() }
    }
}
