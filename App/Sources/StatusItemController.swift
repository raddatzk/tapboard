import AppKit
import SwiftUI

/// The menu bar item: status, on/off, permission, the touch viewer.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate, NSPopoverDelegate {
    private let engine: EdgeEngine
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var settingsWindow: SettingsWindowController?
    private var mainWindow: MainWindowController?
    private let popover = NSPopover()
    private var onboardingWindow: OnboardingWindowController?

    init(engine: EdgeEngine) {
        self.engine = engine
        super.init()
        item.button?.image = NSImage(systemSymbolName: "hand.point.up.left", accessibilityDescription: "tapboard")
        menu.delegate = self
        // A left click opens the popover, a right click the plain menu.
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .transient
        popover.delegate = self
        let content = NSHostingController(rootView: MenuBarView(engine: engine, openApp: { [weak self] in
            self?.popover.performClose(nil)
            self?.showMainWindow()
        }, openSettings: { [weak self] in
            self?.popover.performClose(nil)
            self?.showSettings()
        }))
        // The popover follows the content's height: it changes once the trackpads are known (their
        // proportions) and with the rows shown; a fixed size cut off the top.
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        observe()
    }

    /// Greys the icon out whenever tapboard isn't running, and adds a dot while the permission is
    /// missing (CONCEPT.md "Menu bar icon").
    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            popover.performClose(nil)
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else if popover.isShown {
            popover.performClose(nil)
        } else if let button = item.button {
            engine.viewers.insert("popover")
            engine.refreshValues()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        engine.viewers.remove("popover")
    }

    /// The icon at a glance (docs/UX.md "Icon states"): filled while on, outlined and dimmed while
    /// off or paused, slashed while an excluded app is in front, a dot while a permission is missing.
    private func observe() {
        withObservationTracking {
            item.button?.appearsDisabled = !engine.isRunning
            let symbol = engine.isRunning ? (engine.isExcludedApp ? "hand.raised.slash" : "hand.point.up.left.fill") : "hand.point.up.left"
            item.button?.image = Self.icon(symbol, withDot: engine.status == .needsPermission)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private static func icon(_ name: String, withDot dot: Bool) -> NSImage? {
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: "tapboard") else { return nil }
        symbol.isTemplate = true
        guard dot else { return symbol }
        let size = NSSize(width: max(symbol.size.width, 16) + 4, height: max(symbol.size.height, 16))
        let image = NSImage(size: size, flipped: false) { rect in
            symbol.draw(in: NSRect(x: 0, y: (rect.height - symbol.size.height) / 2,
                                   width: symbol.size.width, height: symbol.size.height))
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.width - 6, y: rect.height - 6, width: 6, height: 6)).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = String(localized: "tapboard needs a permission")
        return image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let status = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        if engine.isRunning {
            let profile = engine.activeProfile.map { String(localized: "Profile: \($0.name)") } ?? String(localized: "Profile: Default")
            let app = engine.profiles.frontmostName.map { " (\($0))" } ?? ""
            let profileItem = NSMenuItem(title: profile + (engine.activeProfile != nil ? app : ""), action: nil, keyEquivalent: "")
            profileItem.isEnabled = false
            menu.addItem(profileItem)
        }
        menu.addItem(.separator())

        if engine.status == .needsPermission {
            menu.addItem(action(String(localized: "Grant Permission…"), #selector(grantPermission)))
        } else if engine.pausedUntil != nil {
            menu.addItem(action(String(localized: "Resume"), #selector(resume)))
        } else {
            let toggle = action(String(localized: "Enabled"), #selector(toggleEnabled))
            toggle.state = engine.isRunning ? .on : .off
            menu.addItem(toggle)
            if engine.isRunning { menu.addItem(action(String(localized: "Pause for 1 Hour"), #selector(pauseOneHour))) }
        }
        menu.addItem(.separator())
        if engine.isRunning { menu.addItem(action(String(localized: "Show Layout"), #selector(showLayout))) }
        menu.addItem(action(String(localized: "Open tapboard…"), #selector(showMainWindow), key: "o"))
        menu.addItem(action(String(localized: "Settings…"), #selector(showSettings), key: ","))
        menu.addItem(action(String(localized: "Welcome & Practice…"), #selector(showOnboarding)))
        menu.addItem(.separator())
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let versionItem = NSMenuItem(title: "Version \(version)", action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        menu.addItem(versionItem)
        let update = action(String(localized: "Check for Updates…"), #selector(checkForUpdates))
        // The menu enables items by their action: no action while Sparkle can't check.
        if !(Updater.shared.isAvailable && Updater.shared.canCheck) { update.action = nil }
        menu.addItem(update)
        menu.addItem(action(String(localized: "Quit tapboard"), #selector(quit), key: "q"))
    }

    private var statusText: String {
        switch engine.status {
        case .stopped:
            if let until = engine.pausedUntil {
                String(localized: "Paused until \(until.formatted(date: .omitted, time: .shortened))")
            } else {
                String(localized: "tapboard is off")
            }
        case .needsPermission: String(localized: "Needs “Device Control and Data Access”")
        case .running: engine.trackpads.count == 1 ? String(localized: "tapboard is on · 1 trackpad")
            : String(localized: "tapboard is on · \(engine.trackpads.count) trackpads")
        case let .failed(message): String(localized: "Error: \(message)")
        }
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func showLayout() { engine.showSharedLayout() }
    @objc private func checkForUpdates() { Updater.shared.checkForUpdates() }

    @objc private func pauseOneHour() { engine.pause(for: 3600) }

    @objc private func resume() { engine.resume() }

    @objc func showOnboarding() {
        if onboardingWindow == nil { onboardingWindow = OnboardingWindowController(engine: engine) }
        onboardingWindow?.showWindow(nil)
    }

    @objc private func toggleEnabled() {
        engine.isRunning ? engine.stop() : engine.start()
    }

    @objc private func grantPermission() {
        engine.requestPermission()
        // The prompt doesn't always show; open the list directly as well (pilcrow spike).
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func showMainWindow() {
        if mainWindow == nil { mainWindow = MainWindowController(engine: engine) }
        mainWindow?.showWindow(nil)
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(engine: engine) { [weak self] in self?.showMainWindow() }
        }
        settingsWindow?.showWindow(nil)
        NSApp.activate()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
