import AppKit
import SwiftUI
import TapboardCore

/// The menu bar popover (docs/UX.md "Menu bar"): on/off, the live trackpad with the layout in use,
/// which profile and why, pause, and the way into the app. A right click on the icon still opens the
/// plain menu.
struct MenuBarView: View {
    @Bindable var engine: EdgeEngine
    let openApp: () -> Void
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "hand.point.up.left.fill")
                    .font(.title2)
                    .foregroundStyle(engine.isRunning ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 1) {
                    Text("tapboard").font(.headline)
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if engine.status == .needsPermission {
                    Button("Grant…") { engine.requestPermission(); openPrivacy() }
                } else {
                    Toggle("On", isOn: Binding { engine.isRunning || engine.pausedUntil != nil } set: { on in
                        if on { engine.pausedUntil != nil ? engine.resume() : engine.start() } else { engine.stop() }
                    })
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
            }

            TrackpadView(engine: engine, layout: engine.layout, mode: .live)
                .frame(width: Self.contentWidth, height: Self.contentWidth / padAspect) // the popover's full width
                .opacity(engine.isRunning ? 1 : 0.45)
                .allowsHitTesting(false)

            profileRow

            HStack(spacing: 8) {
                pauseTile
                tile(engine.settings.showLevelHUD ? String(localized: "HUD on") : String(localized: "HUD off"),
                     symbol: engine.settings.showLevelHUD ? "rectangle.inset.filled" : "rectangle.dashed",
                     active: engine.settings.showLevelHUD) {
                    let on = !engine.settings.showLevelHUD
                    engine.settings.showLevelHUD = on
                    engine.settings.showActionHUD = on
                }
                tile(String(localized: "Haptics"), symbol: engine.settings.hapticsEnabled ? "hand.tap.fill" : "hand.tap",
                     active: engine.settings.hapticsEnabled) {
                    engine.settings.hapticsEnabled.toggle()
                }
            }

            Divider()
            HStack {
                Button("Open tapboard…", action: openApp)
                    .buttonStyle(.borderedProminent)
                Spacer()
                Button(action: openSettings) { Image(systemName: "gearshape") }
                    .help("Settings")
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .help("Quit tapboard")
            }
        }
        .padding(16)
        .frame(width: Self.contentWidth + 32)
    }

    private static let contentWidth: CGFloat = 308

    private var padAspect: CGFloat {
        let pad = engine.trackpads.first(where: \.isBuiltIn) ?? engine.trackpads.first
        let surface = pad?.surface ?? Surface(widthMM: 156, heightMM: 96)
        return surface.widthMM / surface.heightMM
    }

    private var status: String {
        switch engine.status {
        case .needsPermission: return String(localized: "Needs “Device Control and Data Access”")
        case let .failed(message): return String(localized: "Error: \(message)")
        case .stopped:
            if let until = engine.pausedUntil { return String(localized: "Paused until \(until.formatted(date: .omitted, time: .shortened))") }
            return String(localized: "Off")
        case .running:
            if engine.isExcludedApp, let app = engine.profiles.frontmostName { return String(localized: "Resting while \(app) is in front") }
            let count = engine.trackpads.count
            return count == 1 ? String(localized: "On · 1 trackpad") : String(localized: "On · \(count) trackpads")
        }
    }

    private var profileRow: some View {
        HStack(spacing: 10) {
            AppIcon(bundleIDs: engine.profiles.frontmostBundleID.map { [$0] } ?? []).frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(engine.activeProfile?.name ?? String(localized: "Standard")).font(.callout.weight(.semibold))
                Text(engine.activeProfile == nil ? "No profile for \(engine.profiles.frontmostName ?? String(localized: "this app"))"
                                                 : "For \(engine.profiles.frontmostName ?? String(localized: "this app"))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Edit", action: openApp).controlSize(.small)
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }

    /// A click pauses for an hour or resumes; the context menu has other durations.
    private var pauseTile: some View {
        tile(engine.pausedUntil != nil ? String(localized: "Resume") : String(localized: "Pause 1 h"), symbol: engine.pausedUntil != nil ? "play.fill" : "pause.fill",
             active: engine.pausedUntil != nil) {
            engine.togglePause()
        }
        .disabled(!engine.isRunning && engine.pausedUntil == nil)
        .contextMenu {
            Button("Pause for 15 Minutes") { engine.pause(for: 15 * 60) }
            Button("Pause for 1 Hour") { engine.pause(for: 3600) }
            Button("Pause Until Tomorrow") {
                let tomorrow = Calendar.current.startOfDay(for: Date().addingTimeInterval(86_400))
                engine.pause(for: tomorrow.timeIntervalSinceNow)
            }
        }
        .help("Pause for an hour; right-click for other durations")
    }

    private func tile(_ title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { tileLabel(title, symbol: symbol, active: active) }
            .buttonStyle(.plain)
    }

    private func tileLabel(_ title: String, symbol: String, active: Bool) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.title3)
            Text(title).font(.caption)
        }
        .frame(maxWidth: .infinity, minHeight: 54)
        .foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
        .background(active ? AnyShapeStyle(.tint.opacity(0.15)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .rect(cornerRadius: 10))
        .contentShape(Rectangle())
    }

    private func openPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
