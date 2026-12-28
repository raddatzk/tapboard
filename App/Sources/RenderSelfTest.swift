import AppKit
import Profiles
import SwiftUI
import TapboardCore

/// Renders the views that are hard to look at otherwise into PNG files, without a screen
/// recording permission: `--selftest-render <folder>`. Glass doesn't render offscreen, so the
/// images show layout and labels on a dark backdrop, not the final look.
@MainActor
enum RenderSelfTest {
    static func render(engine: EdgeEngine, to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let mixer = TapboardCore.Grid(columns: 4, rows: 3, cells: [
            [.builtin(.mute), nil, nil, nil],
            [.builtin(.playPause), nil, nil, nil],
            [KeyCombo("cmd+s").map(Action.key), .shortcut("Focus"), nil, nil],
        ], controls: [
            GridControl(.fader(.level(.volume)), column: 3, row: 0, width: 1, height: 3),
            GridControl(.xy(x: .midi(controller: 20, channel: 1), y: .midi(controller: 21, channel: 1)),
                        column: 1, row: 0, width: 2, height: 2, name: "Filter"),
        ], name: "Mixer")
        let views: [(String, AnyView, CGSize)] = [
            ("overlay-numpad", AnyView(OverlayView(model: model(.grid(.numpad, page: 0, pageCount: 2, values: [:],
                                                                      pressed: GridCell(row: 1, column: 1)))).background(.black)),
             CGSize(width: 560, height: 430)),
            ("overlay-mixer", AnyView(OverlayView(model: model(.grid(mixer, page: 1, pageCount: 2,
                                                                     values: [0: Point(x: 0.5, y: 0.6), 1: Point(x: 0.3, y: 0.7)],
                                                                     pressed: nil))).background(.black)),
             CGSize(width: 560, height: 430)),
            ("overlay-shared", AnyView(OverlayView(model: model(.shared(engine.layout))).background(.black)),
             CGSize(width: 560, height: 400)),
            ("hud-list", AnyView(HUDView(model: hud(HUDContent(symbol: "clock", kind: .list(
                ["https://example.com", "let x = 1\nlet y = 2", "Meeting notes", "4711", "Short", "Another item", "Seventh", "Eighth"],
                selected: 2, none: String(localized: "Don’t paste")), placement: .edge(.right)))).background(.black)),
             HUDController.size(for: HUDContent(symbol: "", kind: .list(Array(repeating: "", count: 8), selected: 0, none: ""), placement: .edge(.right)))),
        ]
        renderWindows(engine: engine, mixer: mixer, to: folder)
        renderMenuBarIcons(to: folder)
        for (name, view, size) in views {
            let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
            renderer.scale = 2
            guard let image = renderer.cgImage else { print("render: \(name) failed"); continue }
            let rep = NSBitmapImageRep(cgImage: image)
            let file = folder.appending(path: "\(name).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: file)
            print("render: \(file.path)")
        }
    }

    /// The menu bar icon's states, the real template images: at menu bar size on a light and a dark
    /// bar, and enlarged to check the shapes.
    private static func renderMenuBarIcons(to folder: URL) {
        let icons = MenuBarIcon.allCases.map { $0.image() } + [MenuBarIcon.off.image(withDot: true)]
        func row(_ size: CGFloat, _ color: Color, on bar: Color) -> some View {
            HStack(spacing: size) {
                ForEach(icons.indices, id: \.self) { index in
                    Image(nsImage: icons[index]).resizable().frame(width: size, height: size).foregroundStyle(color)
                }
            }
            .frame(maxWidth: .infinity).padding(.vertical, size / 4).background(bar)
        }
        let view = VStack(spacing: 0) {
            row(18, .black, on: Color(white: 0.92))
            row(18, .white, on: Color(white: 0.15))
            row(80, .black, on: Color(white: 0.92))
        }
        let renderer = ImageRenderer(content: view.frame(width: 640))
        renderer.scale = 2
        guard let image = renderer.cgImage else { print("render: menubar-icon failed"); return }
        let file = folder.appending(path: "menubar-icon.png")
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file)
        print("render: \(file.path)")
    }

    /// Views with AppKit controls (forms, pickers, text fields) don't draw in `ImageRenderer`; these
    /// go into an offscreen window and are cached from there, in the light appearance.
    private static func renderWindows(engine: EdgeEngine, mixer: TapboardCore.Grid, to folder: URL) {
        var sample = Profile(name: "Sample", match: ["com.apple.Safari"])
        sample.layout.edges[.bottom] = .stepper(forward: .key(KeyCombo("cmd+]")!), backward: .key(KeyCombo("cmd+[")!), detentMM: 6)
        sample.layout.edges[.right] = .split(lower: .level(.volume), upper: .off)
        sample.layout.corners[.topLeft] = CornerZone(tap: .shortcut("Focus"), double: .key(KeyCombo("cmd+t")!),
                                                          long: Action.shell("open -a Terminal").named("New Terminal"), patterns: ["..-": .url("https://example.com")])
        sample.layout.glyphs = ["M": .url("message://"), "T": Action.shell("open -a Terminal").named("New Terminal")]
        sample.layout.pages = [mixer, .numpad]
        let undo = EdgeZone.stepper(forward: .key(KeyCombo("cmd+shift+z")!), backward: .key(KeyCombo("cmd+z")!), detentMM: 6)
        let tracks = EdgeZone.swipe(forward: .builtin(.nextTrack), backward: .builtin(.previousTrack), distanceMM: nil)
        let split = TapboardCore.Layout(edges: [
            .right: .split(lower: .level(.volume), upper: .level(.brightness)), .left: .split(lower: tracks, upper: .history(.clipboard)),
            .top: .split(lower: .level(.keyboardLight), upper: .off), .bottom: .split(lower: undo, upper: tracks),
        ])
        let profiles = engine.profiles
        // A switched-on preset for its page and the gallery; put back afterwards.
        let savedActive = engine.settings.activePresets
        engine.settings.activePresets = ["davinci-resolve"]
        defer { engine.settings.activePresets = savedActive }
        let views: [(String, AnyView, CGSize)] = [
            ("preset-detail", AnyView(Group {
                if let preset = engine.presets.preset("pomodoro") ?? engine.presets.presets.first {
                    PresetDetail(engine: engine, preset: preset, subtitle: "In every app", action: {}, switchOff: {}, update: {}, close: {})
                }
            }.background(.background)), CGSize(width: 720, height: 760)),
            ("preset-detail-resolve", AnyView(Group {
                if let preset = engine.presets.preset("davinci-resolve") {
                    PresetDetail(engine: engine, preset: preset, subtitle: "DaVinci Resolve", action: {}, switchOff: {}, update: {}, close: {})
                }
            }.background(.background)), CGSize(width: 720, height: 760)),
            ("page-preset", AnyView(LayoutPage(engine: engine, profiles: profiles, target: .preset("davinci-resolve")) { _ in }
                .background(.background)), CGSize(width: 900, height: 1000)),
            ("main-standard", AnyView(MainView(engine: engine, profiles: profiles)), CGSize(width: 1000, height: 820)),
            ("page-trackpad", AnyView(LayoutPage(engine: engine, profiles: profiles, target: .standard) { _ in }.background(.background)), CGSize(width: 900, height: 1000)),
            ("trackpad-standard", AnyView(TrackpadView(engine: engine, layout: engine.baseLayout, mode: .edit, selection: .corner(.topRight)).padding(30)),
             CGSize(width: 820, height: 560)),
            ("trackpad-profile", AnyView(TrackpadView(engine: engine, layout: sample.layout, base: engine.baseLayout, mode: .edit).padding(30)),
             CGSize(width: 820, height: 560)),
            ("trackpad-dark", AnyView(TrackpadView(engine: engine, layout: sample.layout, base: engine.baseLayout, mode: .live).padding(30)
                .background(Color(white: 0.12)).environment(\.colorScheme, .dark)), CGSize(width: 820, height: 560)),
            // Half edges at the width the app window opens with: names and tracks must fit.
            ("trackpad-split", AnyView(TrackpadView(engine: engine, layout: split, mode: .edit, selection: .edge(.right)).padding(20)),
             CGSize(width: 640, height: 410)),
            ("inspector-corner", AnyView(Form { CornerZoneForm(corner: .topLeft, zone: .constant(sample.layout.corners[.topLeft]), inherits: true, engine: engine) }
                .formStyle(.grouped)), CGSize(width: 380, height: 760)),
            ("inspector-edge", AnyView(Form { EdgeZoneForm(edge: .bottom, zone: .constant(sample.layout.edges[.bottom]), inherits: true, engine: engine) }
                .formStyle(.grouped)), CGSize(width: 380, height: 600)),
            ("inspector-edge-split", AnyView(Form { EdgeZoneForm(edge: .right, zone: .constant(sample.layout.edges[.right]), inherits: true, engine: engine) }
                .formStyle(.grouped)), CGSize(width: 380, height: 480)),
            ("library", AnyView(ActionLibraryView(apps: ["com.blackmagic-design.DaVinciResolve"]) { _ in }), CGSize(width: 380, height: 480)),
            ("gallery", AnyView(PresetGallery(engine: engine, profiles: profiles) { _ in }.background(.background)), CGSize(width: 960, height: 720)),
            ("grid-editor", AnyView(GridPagesEditor(pages: sample.layout.pages, inherits: true, engine: engine) { _ in }.padding(20)),
             CGSize(width: 700, height: 620)),
            ("menubar", AnyView(MenuBarView(engine: engine, openApp: {}, openSettings: {}).background(.background)), CGSize(width: 340, height: 520)),
            ("onboarding-practice", AnyView(OnboardingView(engine: engine, launchAtLogin: LaunchAtLogin(), done: {}, step: .practice).background(.background)),
             CGSize(width: 700, height: 680)),
            ("onboarding-presets", AnyView(OnboardingView(engine: engine, launchAtLogin: LaunchAtLogin(), done: {}, step: .presets).background(.background)),
             CGSize(width: 700, height: 680)),
            ("main-profile", AnyView(LayoutPage(engine: engine, profiles: profiles,
                                                target: profiles.library.profiles.first?.file.map(LayoutTarget.profile) ?? .standard) { _ in }
                .background(.background)), CGSize(width: 900, height: 1000)),
            ("settings-general", AnyView(SettingsView(engine: engine, launchAtLogin: LaunchAtLogin(), openMainWindow: {})), CGSize(width: 600, height: 900)),
            ("settings-midi", AnyView(MIDIScriptsTab(engine: engine)), CGSize(width: 600, height: 500)),
        ]
        for (name, view, size) in views {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .aqua)
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            host.frame = NSRect(origin: .zero, size: size)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            let file = folder.appending(path: "\(name).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: file)
            print("render: \(file.path)")
        }
    }

    private static func model(_ content: OverlayContent) -> OverlayModel {
        let model = OverlayModel()
        model.content = content
        return model
    }

    private static func hud(_ content: HUDContent) -> HUDModel {
        let model = HUDModel()
        model.content = content
        return model
    }
}
