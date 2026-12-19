import ActionRunner
import AppKit
import MIDIOut
import Profiles

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var engine: EdgeEngine?
    private var statusItem: StatusItemController?
    private var hud: HUDController?
    private var overlay: LayoutOverlayController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        KeyboardLayout.install() // key labels as the current layout prints them
        _ = Updater.shared // starts Sparkle's daily check (no-op in builds without a signing key)
        let engine = EdgeEngine(settings: SettingsStore.load())
        self.engine = engine
        let hud = HUDController()
        self.hud = hud
        engine.hud = hud
        let overlay = LayoutOverlayController()
        self.overlay = overlay
        engine.overlay = overlay
        overlay.engine = engine
        // The virtual source exists from launch, so music apps list it before the first fader move.
        _ = try? MIDIOutput.shared.endpoint()
        engine.midiSender = { controller, channel, value in
            try? MIDIOutput.shared.controlChange(controller: controller, value: value, channel: channel)
        }
        statusItem = StatusItemController(engine: engine)
        NSApp.mainMenu = makeMainMenu()
        engine.migrateCopiedPresets()
        engine.applyPauseShortcut()
        if !CommandLine.arguments.contains(where: { $0.hasPrefix("--selftest") }) { engine.refreshPresets() }
        engine.start()
        if CommandLine.arguments.contains("--settings") { statusItem?.showSettings() }
        if CommandLine.arguments.contains("--main") { statusItem?.showMainWindow() }
        let isSelfTest = CommandLine.arguments.contains { $0.hasPrefix("--selftest") }
        if CommandLine.arguments.contains("--onboarding") || (!OnboardingWindowController.isDone && !isSelfTest) {
            statusItem?.showOnboarding()
        }
        if CommandLine.arguments.contains("--selftest-hud") {
            Task { await Self.showHUDSamples(hud) }
        }
        if CommandLine.arguments.contains("--selftest-preset-layer") {
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                engine.selfTestPresetLayer()
                NSApp.terminate(nil)
            }
        }
        if CommandLine.arguments.contains("--selftest-presets") {
            Task {
                let catalog = engine.presets
                print("selftest-presets: \(catalog.presets.count) presets, source \(catalog.source), remote \(catalog.remote?.absoluteString ?? "-")")
                await catalog.refresh()
                print("selftest-presets: after refresh \(catalog.presets.count) presets, source \(catalog.source), error \(catalog.lastError ?? "none")")
                for preset in catalog.presets {
                    print("selftest-presets: \(preset.id) \(preset.files.map(\.name)) code \(preset.entry.runsCode)")
                }
                print("selftest-presets: app shortcuts for \(catalog.appShortcuts.count) apps, Resolve: \(AppSuggestions.actions(for: ["com.blackmagic-design.DaVinciResolve"]).map(\.name))")
                for query in ["undo", "zoom in", "volume", "top left", "mail", "nothing-here"] {
                    print("selftest-presets: search “\(query)” → \(catalog.presets.filter { $0.profile.matches(search: query) }.map(\.id))")
                }
                print("selftest-presets: conflict tools \(catalog.conflicts?.tools.count ?? 0), running now \(Conflicts.running())")
                NSApp.terminate(nil)
            }
        }
        if CommandLine.arguments.contains("--selftest-profiles") {
            Task {
                try? await Task.sleep(for: .seconds(1))
                let presets = ProfileLibrary(profiles: engine.presets.presets.filter(\.entry.isForApps).map(\.profile))
                for app in ["com.blackmagic-design.DaVinciResolve", "us.zoom.xos", "com.apple.finder"] {
                    engine.profiles.simulate(library: presets, frontmost: app)
                    let config = engine.recognizerConfig
                    print("selftest: \(app) → \(engine.activeProfile?.name ?? "default"); bottom \(engine.layout.zone(.bottom)); "
                        + "corners \(config.corners.map(\.rawValue).sorted()), long \(config.longPressCorners.map(\.rawValue).sorted())")
                }
                NSApp.terminate(nil)
            }
        }
        if CommandLine.arguments.contains("--selftest-reload") {
            Task {
                try? await Task.sleep(for: .seconds(1))
                let before = engine.trackpads.count
                engine.trackpadsChanged()
                print("selftest: \(before) trackpad(s) before reload, \(engine.trackpads.count) after, status \(engine.status)")
                NSApp.terminate(nil)
            }
        }
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-render"), CommandLine.arguments.count > index + 1 {
            Task {
                try? await Task.sleep(for: .seconds(1))
                RenderSelfTest.render(engine: engine, to: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
                NSApp.terminate(nil)
            }
        }
        if CommandLine.arguments.contains("--selftest-controls") {
            print(engine.selfTestControls())
            NSApp.terminate(nil)
        }
        if CommandLine.arguments.contains("--selftest-gate") {
            Task {
                try? await Task.sleep(for: .seconds(1))
                let result = await engine.selfTestGate()
                print(result)
                NSApp.terminate(nil)
            }
        }
    }

    /// Shows every HUD layout for a moment, for a look or a screenshot. Run with `--selftest-hud`.
    private static func showHUDSamples(_ hud: HUDController) async {
        let samples: [HUDContent] = [
            HUDContent(symbol: "speaker.wave.2.fill", kind: .level(0.5, steps: 16), placement: .edge(.right)),
            HUDContent(symbol: "sun.max.fill", kind: .level(0.75, steps: 16), placement: .edge(.left)),
            HUDContent(symbol: "light.max", kind: .level(0.25, steps: 16), placement: .edge(.top)),
            HUDContent(symbol: "forward.fill", kind: .action("Next track"), placement: .edge(.bottom)),
            HUDContent(symbol: "speaker.slash.fill", kind: .action("Muted"), placement: .corner(.topRight)),
            HUDContent(symbol: "playpause.fill", kind: .action("Play/Pause"), placement: .corner(.bottomLeft)),
        ]
        try? await Task.sleep(for: .seconds(1))
        for sample in samples {
            hud.show(sample)
            print("hud: \(sample.placement)")
            try? await Task.sleep(for: .milliseconds(1000))
        }
        try? await Task.sleep(for: .seconds(2))
        NSApp.terminate(nil)
    }

    /// Opening tapboard again (Finder, Spotlight, Launchpad) shows its window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusItem?.showMainWindow()
        return false
    }

    /// The menu bar while the app window is open; it also gives text fields ⌘C, ⌘V and ⌘Z.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            item.submenu = menu
            main.addItem(item)
        }
        func item(_ title: String, _ action: Selector?, _ key: String, target: AnyObject? = nil,
                  modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = target
            item.keyEquivalentModifierMask = modifiers
            return item
        }
        submenu("tapboard", [
            item(String(localized: "About tapboard"), #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            .separator(),
            item(String(localized: "Settings…"), #selector(StatusItemController.showSettings), ",", target: statusItem),
            .separator(),
            item(String(localized: "Hide tapboard"), #selector(NSApplication.hide(_:)), "h"),
            item(String(localized: "Quit tapboard"), #selector(NSApplication.terminate(_:)), "q"),
        ])
        submenu(String(localized: "Edit"), [
            item(String(localized: "Undo"), Selector(("undo:")), "z"),
            item(String(localized: "Redo"), Selector(("redo:")), "z", modifiers: [.command, .shift]),
            .separator(),
            item(String(localized: "Cut"), #selector(NSText.cut(_:)), "x"),
            item(String(localized: "Copy"), #selector(NSText.copy(_:)), "c"),
            item(String(localized: "Paste"), #selector(NSText.paste(_:)), "v"),
            item(String(localized: "Select All"), #selector(NSText.selectAll(_:)), "a"),
        ])
        submenu(String(localized: "Window"), [
            item(String(localized: "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"),
            item(String(localized: "Close"), #selector(NSWindow.performClose(_:)), "w"),
        ])
        return main
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine?.stop()
    }
}
