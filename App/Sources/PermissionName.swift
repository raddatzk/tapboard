import Foundation

/// The name System Settings gives the one permission tapboard needs (the active event tap): since
/// macOS 27 "Device Control and Data Access", before that "Accessibility" (CONCEPT.md "Risks").
/// Shown in the system language, the way Privacy & Security lists it.
enum PermissionName {
    static var current: String {
        if #available(macOS 27, *) {
            String(localized: "Device Control and Data Access", comment: "The permission's name in System Settings → Privacy & Security on macOS 27")
        } else {
            String(localized: "Accessibility")
        }
    }
}
