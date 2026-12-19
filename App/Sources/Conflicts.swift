import AppKit
import Profiles

/// Other tools that read the trackpad or move the pointer the same way (CONCEPT.md "Open
/// questions & risks": other tools). Two of them fighting over the same touches cause double
/// actions and a jittering pointer, so onboarding and Settings warn while one is running.
enum Conflicts {
    /// Names of the running apps that may fight over the trackpad (the list is in the preset
    /// catalog: presets/_conflicts/tools.yaml).
    @MainActor
    static func running() -> [String] {
        guard let list = PresetCatalog.current?.conflicts else { return [] }
        let own = Bundle.main.bundleIdentifier
        let names = NSWorkspace.shared.runningApplications.compactMap { app -> String? in
            guard app.bundleIdentifier != own, let name = app.localizedName else { return nil }
            return list.matches(name: name, bundleID: app.bundleIdentifier ?? "") ? name : nil
        }
        return Array(Set(names)).sorted()
    }

    static func message(for apps: [String]) -> String {
        let list = ListFormatter.localizedString(byJoining: apps)
        return String(localized: "\(list) is running. It may react to the same touches: switch off its trackpad edges and corners, or quit it, to avoid double actions.")
    }
}
