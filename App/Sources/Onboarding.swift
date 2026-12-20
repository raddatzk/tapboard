import AppKit
import Profiles
import SwiftUI
import TapboardCore

/// First launch (docs/UX.md "Onboarding"), three steps: the one permission with a deep link and
/// what to switch on by hand, a practice round on the live trackpad where each zone ticks off, and
/// presets for the apps that are installed plus open at login. Also reachable from the menu.
@MainActor
final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    static let doneKey = "onboardingDone"
    private let engine: EdgeEngine

    static var isDone: Bool { UserDefaults.standard.bool(forKey: doneKey) }

    init(engine: EdgeEngine) {
        self.engine = engine
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 680),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = String(localized: "Welcome to tapboard")
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        super.init(window: window)
        let view = OnboardingView(engine: engine, launchAtLogin: LaunchAtLogin()) { [weak self] in
            UserDefaults.standard.set(true, forKey: Self.doneKey)
            self?.close()
        }
        window.contentView = NSHostingView(rootView: view)
        window.center()
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func showWindow(_ sender: Any?) {
        engine.viewers.insert("onboarding")
        engine.resetPractice()
        super.showWindow(sender)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        engine.viewers.remove("onboarding")
    }
}

struct OnboardingView: View {
    enum Step: Int, CaseIterable { case permission, practice, presets }

    let engine: EdgeEngine
    @Bindable var launchAtLogin: LaunchAtLogin
    let done: () -> Void
    @State var step = Step.permission
    @State private var conflicts = Conflicts.running()
    /// Presets for installed apps, ticked to be added at the end.
    @State private var chosen: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .permission: permission
                case .practice: practice
                case .presets: presets
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 36)
            .padding(.top, 40)
            Divider()
            HStack {
                HStack(spacing: 6) {
                    ForEach(Step.allCases, id: \.self) { s in
                        Capsule().fill(s == step ? Color.accentColor : .secondary.opacity(0.3))
                            .frame(width: s == step ? 18 : 7, height: 7)
                    }
                }
                .animation(.default, value: step)
                Spacer()
                if step != .permission {
                    Button("Back") { step = Step(rawValue: step.rawValue - 1) ?? .permission }
                }
                Button(step == .presets ? "Start Using tapboard" : "Continue") {
                    if let next = Step(rawValue: step.rawValue + 1) { step = next } else { finish() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(step == .permission && engine.status == .needsPermission)
            }
            .padding(16)
        }
        .frame(width: 700, height: 680)
        .onChange(of: engine.status) { _, status in
            if step == .permission, status == .running { step = .practice }
        }
        .onAppear { chosen = Set(installedPresets.map(\.id)) }
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "hand.point.up.left.fill").font(.system(size: 40)).foregroundStyle(.tint)
            Text("Your trackpad, as a control surface").font(.largeTitle.bold())
            Text("Slide along an edge to change a setting and feel every step; tap a corner to run an action. Everything else works as before: a touch only counts if it starts right at the edge.")
                .font(.title3).foregroundStyle(.secondary)
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Label("One permission: \(PermissionName.current)", systemImage: "lock.shield").font(.headline)
                    Text("It keeps the pointer still while you use an edge. Reading the trackpad needs no permission, and tapboard never records what you type.")
                        .foregroundStyle(.secondary)
                    if engine.status == .needsPermission {
                        HStack {
                            Button("Open System Settings") {
                                engine.requestPermission()
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            ProgressView().controlSize(.small).padding(.leading, 8)
                            Text("Switch on tapboard there; this window notices on its own.").foregroundStyle(.secondary)
                        }
                    } else {
                        Label("Permission granted", systemImage: "checkmark.seal.fill").font(.title3).foregroundStyle(.green)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !conflicts.isEmpty {
                Label(Conflicts.message(for: conflicts), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
    }

    private var practice: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Try it").font(.largeTitle.bold())
            Text(nextHint).font(.title3).foregroundStyle(.secondary)
                .animation(.default, value: nextHint)
            TrackpadView(engine: engine, layout: engine.baseLayout, mode: .practice)
                .padding(.vertical, 6)
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("\(practicedCount) of \(practiceTotal) tried").foregroundStyle(.secondary)
            }
        }
    }

    private var activeEdges: [TapboardCore.Edge] { [TapboardCore.Edge.right, .left, .top, .bottom].filter { !engine.baseLayout.zone($0).isOff } }
    private var activeCorners: [Corner] { Corner.allCases.filter { !engine.baseLayout.zone($0).isOff } }
    private var practiceTotal: Int { activeEdges.count + activeCorners.count }
    private var practicedCount: Int {
        activeEdges.filter(engine.practicedEdges.contains).count + activeCorners.filter(engine.practicedCorners.contains).count
    }

    /// What to try next, in words.
    private var nextHint: String {
        if let edge = activeEdges.first(where: { !engine.practicedEdges.contains($0) }) {
            return String(localized: "Next: \(edge.title) – slide along it (\(engine.baseLayout.zone(edge).label(on: edge) ?? "")).")
        }
        if let corner = activeCorners.first(where: { !engine.practicedCorners.contains($0) }) {
            return String(localized: "Next: the corner \(corner.title) – \(engine.baseLayout.zone(corner).summary ?? "").")
        }
        return String(localized: "All tried. Each edge and corner can do something else: click it in the app window.")
    }

    private var installedPresets: [PresetCatalog.Preset] {
        engine.presets.presets.filter { PresetGallery.isOnThisMac($0) && !$0.entry.runsCode }
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Make it yours").font(.largeTitle.bold())
            Text(installedPresets.isEmpty
                 ? "Profiles change the zones for one app. The app window has presets for many apps, made by the tapboard community."
                 : "These apps are installed and have a preset: the edges and corners change while one of them is in front.")
                .font(.title3).foregroundStyle(.secondary)
            if !installedPresets.isEmpty {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(installedPresets) { card in
                            Toggle(isOn: Binding { chosen.contains(card.id) } set: { on in
                                if on { chosen.insert(card.id) } else { chosen.remove(card.id) }
                            }) {
                                HStack(spacing: 10) {
                                    AppIcon(bundleIDs: card.entry.apps).frame(width: 28, height: 28)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(card.profile.name).font(.headline)
                                        Text(card.entry.summary).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                            }
                            .toggleStyle(.checkbox)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(maxHeight: 300)
            }
            Divider()
            Toggle("Open tapboard at login", isOn: $launchAtLogin.isEnabled)
                .toggleStyle(.switch)
            if launchAtLogin.needsApproval {
                Button("Allow in Login Items…") { launchAtLogin.openLoginItems() }
            }
            Text("tapboard lives in the menu bar: click its icon for the layout in use and pause; “Open tapboard…” shows every edge, corner and profile.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func finish() {
        for preset in installedPresets where chosen.contains(preset.id) && engine.state(of: preset) == .off {
            engine.activate(preset.id)
        }
        done()
    }
}
