import Foundation
import Observation
import os
import ServiceManagement
import TapboardCore

/// Keeps `Settings` in the user defaults as JSON (profiles as files come with v0.2).
enum SettingsStore {
    private static let key = "settings"
    private static let log = Logger(subsystem: "me.raddatz.tapboard", category: "settings")

    static func load() -> Settings {
        guard let data = UserDefaults.standard.data(forKey: key) else { return .standard }
        do {
            return try JSONDecoder().decode(Settings.self, from: data)
        } catch {
            log.error("unreadable settings, using the defaults: \(String(describing: error), privacy: .public)")
            return .standard
        }
    }

    static func save(_ settings: Settings) {
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(settings), forKey: key)
        } catch {
            log.error("could not save settings: \(String(describing: error), privacy: .public)")
        }
    }
}

/// Launch at login through `SMAppService` (the system keeps the state; nothing to store here).
@MainActor
@Observable
final class LaunchAtLogin {
    private(set) var status: SMAppService.Status = SMAppService.mainApp.status
    private(set) var error: String?

    var isEnabled: Bool {
        get { status == .enabled || status == .requiresApproval }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
            status = SMAppService.mainApp.status
        }
    }

    var needsApproval: Bool { status == .requiresApproval }

    func refresh() { status = SMAppService.mainApp.status }

    func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }
}
